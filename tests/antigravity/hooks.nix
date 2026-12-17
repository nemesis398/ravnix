# The Antigravity user-level hooks file (modules/common/antigravity/hooks.nix):
# the activation step keeps ~/.gemini/config/hooks.json with ravnix's group
# PreToolUse (matcher run_command) pointing at the store shim with
# ravnix-command-guard, and leaves every other top-level group as the user
# left it. A missing file is created with mode 600 in a directory made 700; a
# second switch changes nothing; a non-object file is left untouched with one
# warning line on stderr. With the command guard off (or the module off), only
# the ravnix group is removed, the user's groups stay, and the state file is
# deleted. DRY_RUN writes nothing.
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
  statePath = "${enabled.config.xdg.stateHome}/ravnix/antigravity-hooks.json";
  statePathPattern = lib.replaceStrings [ "/" ] [ "\\/" ] statePath;

  ravnixPackages = import ../../lib/ravnix-packages.nix { inherit lib; } {
    packagesDir = ../../packages;
    toolsDir = ../../tools;
  };
  ravnix = pkgs.ravnix or (pkgs.extend ravnixPackages.overlay).ravnix;
  shim = ../../scripts/hooks/shim/agent-hook-shim;
  guard = lib.getExe ravnix.ravnix-command-guard;
  expectedCommand = "${shim} PreToolUse ${guard}";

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
      ;
    defaultOn = if enabled.config.ravnix.antigravity.commandGuard.enable then "1" else "0";
    defaultOff = if off.config.ravnix.antigravity.commandGuard.enable then "1" else "0";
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
    # switch <activation> <target> <statefile> <name>...: runs those steps with
    # the hooks path pointed at TARGET and the state file at STATEFILE.
    switch() {
      local activate=$1 target=$2 statefile=$3 script
      shift 3
      script=$(steps "$activate" "$@")
      [ -n "$script" ] || return 1
      script=''${script//\/home\/alice\/.gemini\/config\/hooks.json/$target}
      script=''${script//${statePathPattern}/$statefile}
      ${lib.getExe pkgs.bash} -eu -o pipefail -c "$script"
    }

    [ "$defaultOn" = 1 ]
    check "the command guard defaults to on with Antigravity enabled" $?
    [ "$defaultOff" = 0 ]
    check "the command guard defaults to off when Antigravity is off" $?

    mkdir -p state work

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
    state_main=$PWD/state/main.json
    switch ${activation} "$PWD/work/hooks.json" "$state_main" ravnixAntigravityHooks
    rc=$?
    [ "$rc" = 0 ] &&
      [ "$(jq -r '.ravnix.PreToolUse[0].matcher' work/hooks.json)" = run_command ] &&
      [ "$(jq -r '.ravnix.PreToolUse[0].hooks | length' work/hooks.json)" = 1 ] &&
      [ "$(jq -r '.ravnix.PreToolUse[0].hooks[0].type' work/hooks.json)" = command ] &&
      [ "$(jq -r '.ravnix.PreToolUse[0].hooks[0].timeout' work/hooks.json)" = 70 ] &&
      [ "$(jq -r '.ravnix.PreToolUse[0].hooks[0].command' work/hooks.json)" = "$expectedCommand" ]
    check "enabled puts the ravnix group with the shim PreToolUse command and timeout 70 in place" $?

    jq -e -cS '.user == {"PreToolUse":[{"matcher":"run_command","hooks":[{"type":"command","command":"echo user","timeout":5}]}]}
      and .other == {"Stop":[]}' work/hooks.json >/dev/null
    check "a user group present before survives unchanged" $?

    set -- $expectedCommand
    [ $# = 3 ] && [ "$2" = PreToolUse ] && [ -x "$1" ] && [ -x "$3" ]
    check "the shim and guard store paths exist and are executable" $?

    [ -f "$state_main" ] &&
      [ "$(stat -c %a "$state_main")" = 600 ] &&
      jq -e '.ravnix.PreToolUse[0].hooks[0].timeout == 70' "$state_main" >/dev/null
    check "the state file records the ravnix group with mode 600" $?

    cp work/hooks.json work-first.json
    switch ${activation} "$PWD/work/hooks.json" "$state_main" ravnixAntigravityHooks
    [ $? = 0 ] && cmp -s work/hooks.json work-first.json
    check "a second switch changes nothing" $?

    jq '.hand = {"PreToolUse":[]}' work/hooks.json >work/tmp.json && mv work/tmp.json work/hooks.json
    switch ${activation} "$PWD/work/hooks.json" "$state_main" ravnixAntigravityHooks
    [ $? = 0 ] &&
      jq -e '.hand == {"PreToolUse":[]}
        and .user.PreToolUse[0].hooks[0].command == "echo user"
        and .ravnix.PreToolUse[0].hooks[0].timeout == 70' work/hooks.json >/dev/null
    check "a group the user added by hand survives the next switch" $?

    rm -rf work/new
    switch ${activation} "$PWD/work/new/config/hooks.json" "$PWD/state/new.json" ravnixAntigravityHooks
    rc=$?
    [ "$rc" = 0 ] &&
      [ "$(stat -c %a work/new/config/hooks.json)" = 600 ] &&
      [ "$(stat -c %a work/new/config)" = 700 ] &&
      jq -e --arg cmd "$expectedCommand" '.ravnix.PreToolUse[0].hooks[0].command == $cmd' work/new/config/hooks.json >/dev/null
    check "a missing hooks file is created with mode 600 in a directory made 700" $?

    # Disabled: the ravnix group goes, the user's groups stay, the state file
    # goes.
    user_off=$PWD/work/off-hooks.json
    printf '{"user":{"Stop":[]}}\n' >"$user_off"
    off_state=$PWD/state/off.json
    switch ${activation} "$user_off" "$off_state" ravnixAntigravityHooks
    switch ${guardOffActivation} "$user_off" "$off_state" ravnixAntigravityHooks
    rc=$?
    [ "$rc" = 0 ] &&
      jq -e '.user == {"Stop":[]} and (has("ravnix") | not)' "$user_off" >/dev/null &&
      [ ! -e "$off_state" ]
    check "with the command guard off only the ravnix group goes, the user group stays and the state file is deleted" $?

    user_off2=$PWD/work/off-hooks-2.json
    printf '{"user":{"Stop":[]},"ravnix":{"PreToolUse":[]}}\n' >"$user_off2"
    module_state=$PWD/state/module-off.json
    switch ${activation} "$user_off2" "$module_state" ravnixAntigravityHooks
    switch ${offActivation} "$user_off2" "$module_state" ravnixAntigravityHooks
    rc=$?
    [ "$rc" = 0 ] &&
      jq -e '.user == {"Stop":[]} and (has("ravnix") | not)' "$user_off2" >/dev/null &&
      [ ! -e "$module_state" ]
    check "with the module off only the ravnix group goes and the user group stays" $?

    # Off with no hooks file makes nothing.
    switch ${offActivation} "$PWD/work/absent/config/hooks.json" "$PWD/state/absent.json" ravnixAntigravityHooks
    rc=$?
    [ "$rc" = 0 ] && [ ! -e work/absent ] && [ ! -e state/absent.json ]
    check "with the module off and no hooks file nothing is made, not even the directory" $?

    # A non-object file is left alone with one warning line on stderr.
    for bad in '[]' '"hello"' 'not json'; do
      printf '%s\n' "$bad" >work/bad.json
      cp work/bad.json work/bad-before.json
      bad_state=$PWD/state/bad.json
      rm -f "$bad_state"
      switch ${activation} "$PWD/work/bad.json" "$bad_state" ravnixAntigravityHooks 2>work/bad.err
      rc=$?
      [ "$rc" = 0 ] && cmp -s work/bad.json work/bad-before.json &&
        [ "$(wc -l <work/bad.err)" = 1 ] &&
        grep -q 'not a JSON object' work/bad.err &&
        [ ! -e "$bad_state" ]
      check "a non-object hooks file ($bad) is left untouched with one warning line" $?
    done

    printf '{"user":{}}\n' >work/dry.json
    cp work/dry.json work/dry-before.json
    DRY_RUN=1 switch ${activation} "$PWD/work/dry.json" "$PWD/state/dry.json" ravnixAntigravityHooks >work/dry.out 2>&1
    rc=$?
    [ "$rc" = 0 ] && cmp -s work/dry.json work/dry-before.json &&
      [ ! -e "$PWD/state/dry.json" ] && grep -q 'Would' work/dry.out
    check "DRY_RUN writes nothing and says what it would do" $?

    [ "$fail" = 0 ] || exit 1
    touch "$out"
  ''
