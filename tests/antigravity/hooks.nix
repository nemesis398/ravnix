# The Antigravity user-level hooks file (modules/common/antigravity/hooks.nix):
# the activation step keeps ~/.gemini/config/hooks.json with ravnix's group
# PreToolUse (matchers run_command and send_command_input) pointing at the
# store shim wrapper with the guard wrapper, and leaves every other top-level
# group as the user left it. A missing file is created with mode 600 in a
# directory made 700; a second switch changes nothing; a non-object file or a
# symlink into the store is left untouched with one warning line on stderr.
# With the command guard off (or the module off), only the ravnix group is
# removed and the user's groups stay. The command string the module writes is
# run end to end under env -i PATH= through sh -c with Antigravity's JSON, and
# a guard that crashes becomes a deny. DRY_RUN writes nothing.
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

  enabled = hm [
    self.homeModules.antigravity
    { ravnix.antigravity.enable = true; }
  ];
  guardOff = hm [
    self.homeModules.antigravity
    {
      ravnix.antigravity.enable = true;
      ravnix.antigravity.commandGuard.enable = false;
    }
  ];
  off = hm [ self.homeModules.antigravity ];

  hooksPath = "/home/alice/.gemini/config/hooks.json";

  ravnixPackages = import ../../lib/ravnix-packages.nix { inherit lib; } {
    packagesDir = ../../packages;
    toolsDir = ../../tools;
  };
  ravnix = pkgs.ravnix or (pkgs.extend ravnixPackages.overlay).ravnix;
  shim = ../../scripts/hooks/shim/agent-hook-shim;
  guard = lib.getExe ravnix.ravnix-command-guard;
  wrappers = import ../../modules/common/antigravity/hook-wrappers.nix { inherit pkgs lib; };
  shimWrapper = wrappers.shim shim;
  guardWrapper = wrappers.guard guard;
  # Half an answer, then a crash: the wrapper must not pass the half on,
  # which the shim would read as a plain reply, an allow.
  crashStandIn = pkgs.writeShellScript "ravnix-command-guard-crash" ''
    printf '%s' '{"hookSpecificOutput":{"permissionDecision":"al'
    exit 139
  '';
  crashWrapper = wrappers.guard crashStandIn;
  expectedCommand = "${shimWrapper} PreToolUse ${guardWrapper}";

  activation = enabled.activationPackage;
  guardOffActivation = guardOff.activationPackage;
  offActivation = off.activationPackage;
in
pkgs.runCommand "antigravity-hooks"
  {
    nativeBuildInputs = [
      pkgs.bash
      pkgs.coreutils
      pkgs.diffutils
      pkgs.gnugrep
      pkgs.jq
    ];
    inherit
      activation
      guardOffActivation
      offActivation
      expectedCommand
      guard
      guardWrapper
      crashWrapper
      ;
    defaultOn = if enabled.config.ravnix.antigravity.commandGuard.enable then "1" else "0";
    defaultOff = if off.config.ravnix.antigravity.commandGuard.enable then "1" else "0";
    storeDir = builtins.storeDir;
  }
  ''
    set +e
    fail=0
    check() {
      if [ "$2" = 0 ]; then echo "  ok   $1"; else echo "  FAIL $1"; fail=1; fi
    }

    # steps <activation> <name>...: the named steps of its activate script.
    steps() {
      local activate=$1/activate name
      shift
      echo 'errorEcho() { echo "$@" >&2; }'
      for name; do
        awk -v s="$name" '
          $0 == "_iNote \"Activating %s\" \"" s "\"" { on = 1; next }
          on && /^_iNote "Activating %s"/ { exit }
          on' "$activate"
      done
    }
    # switch <activation> <target> <name>...: runs those steps with the hooks
    # path pointed at TARGET.
    switch() {
      local activate=$1 target=$2 script
      shift 2
      script=$(steps "$activate" "$@")
      [ -n "$script" ] || return 1
      script=''${script//\/home\/alice\/.gemini\/config\/hooks.json/$target}
      ${lib.getExe pkgs.bash} -eu -o pipefail -c "$script"
    }

    # agy's PreToolUse JSON for run_command with CommandLine $1.
    agy_run_input() {
      jq -nc --arg cmd "$1" '{
        hookEventName: "PreToolUse",
        conversationId: "00000000-0000-0000-0000-000000000000",
        cwd: "/tmp",
        workspacePaths: ["/tmp"],
        toolCall: {name: "run_command", args: {CommandLine: $cmd}}
      }'
    }

    # run_e2e <command> <input>: runs the command as agy does, through sh -c
    # with an empty environment except HOME, and prints its stdout.
    run_e2e() {
      printf '%s\n' "$2" | env -i PATH= HOME=/home/alice "$sh_bin" -c "$1" 2>work/e2e.err
    }

    [ "$defaultOn" = 1 ]
    check "the command guard defaults to on with Antigravity enabled" $?
    [ "$defaultOff" = 0 ]
    check "the command guard defaults to off when Antigravity is off" $?

    mkdir -p work
    sh_bin=$(command -v sh)

    cat >work/hooks.json <<'EOF'
    {
      "user": {
        "PreToolUse": [
          {
            "matcher": "run_command",
            "hooks": [
              { "type": "command", "command": "echo user", "timeout": 5 }
            ]
          }
        ]
      },
      "other": { "Stop": [] }
    }
    EOF
    chmod 600 work/hooks.json
    switch ${activation} "$PWD/work/hooks.json" ravnixAntigravityHooks
    rc=$?
    [ "$rc" = 0 ] &&
      jq -e --arg cmd "$expectedCommand" '
        (.ravnix.PreToolUse | length == 2)
        and ([.ravnix.PreToolUse[].matcher] | sort == ["run_command", "send_command_input"])
        and all(.ravnix.PreToolUse[];
          (.hooks | length == 1)
          and .hooks[0].type == "command"
          and .hooks[0].timeout == 70
          and .hooks[0].command == $cmd)
      ' work/hooks.json >/dev/null
    check "enabled puts the ravnix group with run_command and send_command_input entries, the wrapper command and timeout 70" $?

    module_command=$(jq -r '.ravnix.PreToolUse[0].hooks[0].command' work/hooks.json)

    jq -e -cS '.user == {"PreToolUse":[{"matcher":"run_command","hooks":[{"type":"command","command":"echo user","timeout":5}]}]}
      and .other == {"Stop":[]}' work/hooks.json >/dev/null
    check "a user group present before survives unchanged" $?

    set -- $expectedCommand
    [ $# = 3 ] && [ "$2" = PreToolUse ] && [ -x "$1" ] && [ -x "$3" ] && [ -x "$guard" ]
    check "the shim wrapper, guard wrapper and guard store paths exist and are executable" $?

    cp work/hooks.json work-first.json
    switch ${activation} "$PWD/work/hooks.json" ravnixAntigravityHooks
    [ $? = 0 ] && cmp -s work/hooks.json work-first.json
    check "a second switch changes nothing" $?

    jq '.hand = {"PreToolUse":[]}' work/hooks.json >work/tmp.json && mv work/tmp.json work/hooks.json
    switch ${activation} "$PWD/work/hooks.json" ravnixAntigravityHooks
    [ $? = 0 ] &&
      jq -e '.hand == {"PreToolUse":[]}
        and .user.PreToolUse[0].hooks[0].command == "echo user"
        and .ravnix.PreToolUse[0].hooks[0].timeout == 70' work/hooks.json >/dev/null
    check "a group the user added by hand survives the next switch" $?

    rm -rf work/new
    switch ${activation} "$PWD/work/new/config/hooks.json" ravnixAntigravityHooks
    rc=$?
    [ "$rc" = 0 ] &&
      [ "$(stat -c %a work/new/config/hooks.json)" = 600 ] &&
      [ "$(stat -c %a work/new/config)" = 700 ] &&
      jq -e --arg cmd "$expectedCommand" '.ravnix.PreToolUse[0].hooks[0].command == $cmd' work/new/config/hooks.json >/dev/null
    check "a missing hooks file is created with mode 600 in a directory made 700" $?

    # End to end: the command from hooks.json under an empty PATH.
    e2e_out=$(run_e2e "$module_command" "$(agy_run_input 'sudo ls')")
    rc=$?
    [ "$rc" = 0 ] && jq -e '.decision == "deny"' <<<"$e2e_out" >/dev/null 2>&1
    check "the module command with an empty PATH denies sudo ls" $?

    e2e_out=$(run_e2e "$module_command" "$(agy_run_input 'git push')")
    rc=$?
    [ "$rc" = 0 ] && jq -e '.decision == "deny"' <<<"$e2e_out" >/dev/null 2>&1
    check "the module command with an empty PATH denies git push (AGENT_HARNESS from the shim)" $?

    e2e_out=$(run_e2e "$module_command" "$(agy_run_input 'ls')")
    rc=$?
    [ "$rc" = 0 ] && jq -e '.decision == "allow"' <<<"$e2e_out" >/dev/null 2>&1
    check "the module command with an empty PATH allows ls" $?

    crash_command=''${module_command/"$guardWrapper"/"$crashWrapper"}
    e2e_out=$(run_e2e "$crash_command" "$(agy_run_input 'ls')")
    rc=$?
    [ "$rc" = 0 ] && jq -e '.decision == "deny"
      and (.reason | contains("ravnix-command-guard failed (exit 139); refusing"))' \
      <<<"$e2e_out" >/dev/null 2>&1
    check "a guard that dies with exit 139 becomes a deny through the wrapper" $?

    # Disabled: the ravnix group goes, the user's groups stay.
    user_off=$PWD/work/off-hooks.json
    printf '{"user":{"Stop":[]}}\n' >"$user_off"
    switch ${activation} "$user_off" ravnixAntigravityHooks
    switch ${guardOffActivation} "$user_off" ravnixAntigravityHooks
    rc=$?
    [ "$rc" = 0 ] &&
      jq -e '.user == {"Stop":[]} and (has("ravnix") | not)' "$user_off" >/dev/null
    check "with the command guard off only the ravnix group goes and the user group stays" $?

    user_off2=$PWD/work/off-hooks-2.json
    printf '{"user":{"Stop":[]},"ravnix":{"PreToolUse":[]}}\n' >"$user_off2"
    switch ${activation} "$user_off2" ravnixAntigravityHooks
    switch ${offActivation} "$user_off2" ravnixAntigravityHooks
    rc=$?
    [ "$rc" = 0 ] &&
      jq -e '.user == {"Stop":[]} and (has("ravnix") | not)' "$user_off2" >/dev/null
    check "with the module off only the ravnix group goes and the user group stays" $?

    # Off with no hooks file makes nothing.
    switch ${offActivation} "$PWD/work/absent/config/hooks.json" ravnixAntigravityHooks
    rc=$?
    [ "$rc" = 0 ] && [ ! -e work/absent ]
    check "with the module off and no hooks file nothing is made, not even the directory" $?

    # A non-object file is left alone with one warning line on stderr.
    for bad in '[]' '"hello"' 'not json'; do
      printf '%s\n' "$bad" >work/bad.json
      cp work/bad.json work/bad-before.json
      switch ${activation} "$PWD/work/bad.json" ravnixAntigravityHooks 2>work/bad.err
      rc=$?
      [ "$rc" = 0 ] && cmp -s work/bad.json work/bad-before.json &&
        [ "$(wc -l <work/bad.err)" = 1 ] &&
        grep -q 'not a JSON object' work/bad.err
      check "a non-object hooks file ($bad) is left untouched with one warning line" $?
    done

    # A symlink into the store is left alone with one warning line.
    ln -s "$storeDir/ravnix-antigravity-hooks-test.json" work/link.json
    switch ${activation} "$PWD/work/link.json" ravnixAntigravityHooks 2>work/link.err
    rc=$?
    [ "$rc" = 0 ] && [ -L work/link.json ] &&
      [ "$(wc -l <work/link.err)" = 1 ] &&
      grep -q 'leaving' work/link.err &&
      grep -q 'symlink' work/link.err &&
      grep -q 'work/link.json' work/link.err
    check "a hooks file that is a symlink into the store is left alone with one warning line" $?

    printf '{"user":{}}\n' >work/dry.json
    cp work/dry.json work/dry-before.json
    DRY_RUN=1 switch ${activation} "$PWD/work/dry.json" ravnixAntigravityHooks >work/dry.out 2>&1
    rc=$?
    [ "$rc" = 0 ] && cmp -s work/dry.json work/dry-before.json &&
      grep -q 'Would' work/dry.out
    check "DRY_RUN writes nothing and says what it would do" $?

    [ "$fail" = 0 ] || exit 1
    touch "$out"
  ''
