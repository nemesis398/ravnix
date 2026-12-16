# The Antigravity settings merge (modules/common/antigravity): the
# activation step merges ravnix.antigravity.settings into
# ~/.gemini/antigravity-cli/settings.json through claude/settings/cas.sh.
# Declared keys replace the file's value (whole arrays included, except the
# three permission lists), the rest stays, a second switch changes nothing,
# and a key the user adds by hand survives every switch. The permission lists
# permissions.allow, permissions.ask and permissions.deny merge by rule: what
# ravnix declared last is recorded in a state file (mode 0600), and on a
# switch ravnix's old rules are replaced by ravnix's new ones while the user's
# own rules stay in their order. The defaults colorScheme = "terminal" and
# toolPermission = "always-proceed" are set by the module, and a stand-in
# with a user key and colorScheme = "dark" ends with the user key kept and
# colorScheme = "terminal". With the module off, the cleanup step takes out
# what the state file says ravnix wrote where the file still holds ravnix's
# value (rules it added go from the lists, the user's rules stay), keeps the
# user's keys, deletes the state file, and a missing settings file creates
# nothing (not even ~/.gemini).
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

  settingsPath = "/home/alice/.gemini/antigravity-cli/settings.json";
  statePath = "${home.config.xdg.stateHome}/ravnix/antigravity-settings.json";
  statePathPattern = lib.replaceStrings [ "/" ] [ "\\/" ] statePath;
  home = hm [
    self.homeModules.antigravity
    {
      ravnix.antigravity.enable = true;
      ravnix.antigravity.settings.extra = [ 1 2 ];
    }
  ];
  rules = hm [
    self.homeModules.antigravity
    {
      ravnix.antigravity.enable = true;
      ravnix.antigravity.permissions.allow = [
        "command(ravnix-keep)"
        "command(ravnix-drop)"
      ];
    }
  ];
  keptOnly = hm [
    self.homeModules.antigravity
    {
      ravnix.antigravity.enable = true;
      ravnix.antigravity.permissions.allow = [ "command(ravnix-keep)" ];
    }
  ];
  off = hm [ self.homeModules.antigravity ];
  activation = home.activationPackage;
  rulesActivation = rules.activationPackage;
  keptActivation = keptOnly.activationPackage;
  offActivation = off.activationPackage;
in
pkgs.runCommand "antigravity-settings"
  {
    nativeBuildInputs = [
      pkgs.bash
      pkgs.coreutils
      pkgs.diffutils
      pkgs.gnugrep
      pkgs.jq
    ];
    inherit activation offActivation rulesActivation keptActivation;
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
    # the settings path pointed at TARGET and the state file at STATEFILE.
    switch() {
      local activate=$1 target=$2 statefile=$3 script
      shift 3
      script=$(steps "$activate" "$@")
      [ -n "$script" ] || return 1
      script=''${script//\/home\/alice\/.gemini\/antigravity-cli\/settings.json/$target}
      script=''${script//${statePathPattern}/$statefile}
      ${lib.getExe pkgs.bash} -eu -o pipefail -c "$script"
    }

    mkdir -p state

    # A stand-in settings.json of the user's, with a user key and the old
    # scheme.
    cat >settings.json <<'EOF'
    {
      "foo": "mine",
      "colorScheme": "dark",
      "toolPermission": "request-review",
      "extra": [9],
      "other": { "keep": true }
    }
    EOF
    chmod 600 settings.json
    state_main=$PWD/state/main.json
    switch ${activation} "$PWD/settings.json" "$state_main" ravnixAntigravitySettings
    rc=$?
    [ "$rc" = 0 ] &&
      [ "$(jq -r .foo settings.json)" = mine ] &&
      [ "$(jq -r .colorScheme settings.json)" = terminal ] &&
      [ "$(jq -r .toolPermission settings.json)" = always-proceed ] &&
      [ "$(jq -c .extra settings.json)" = '[1,2]' ] &&
      [ "$(jq -r .other.keep settings.json)" = true ] &&
      [ "$(stat -c %a settings.json)" = 600 ]
    check "a switch keeps the user key, replaces the declared keys with the defaults and the declared settings, and keeps the mode" $?

    cp settings.json first.json
    switch ${activation} "$PWD/settings.json" "$state_main" ravnixAntigravitySettings
    [ $? = 0 ] && cmp -s settings.json first.json
    check "a second switch changes nothing" $?

    jq '.handAdded = "yes"' settings.json >tmp.json && mv tmp.json settings.json
    switch ${activation} "$PWD/settings.json" "$state_main" ravnixAntigravitySettings
    [ $? = 0 ] &&
      [ "$(jq -r .handAdded settings.json)" = yes ] &&
      [ "$(jq -r .foo settings.json)" = mine ] &&
      [ "$(jq -r .colorScheme settings.json)" = terminal ]
    check "a key the user added by hand survives the next switch" $?

    rm -f settings.json
    switch ${activation} "$PWD/settings.json" "$state_main" ravnixAntigravitySettings
    rc=$?
    [ "$rc" = 0 ] && [ "$(stat -c %a settings.json)" = 600 ]
    check "a missing settings file is made with mode 600" $?
    jq -e '.colorScheme == "terminal" and .toolPermission == "always-proceed" and .extra == [1,2]' settings.json >/dev/null
    check "a missing settings file gets the defaults and the declared settings" $?

    # The rules and the state file. A fresh state path means a first switch.
    rules_state=$PWD/state/rules.json
    rules_settings=$PWD/rules-settings.json
    cat >"$rules_settings" <<'EOF'
    {"permissions":{"allow":["command(user-before)"]},"colorScheme":"dark"}
    EOF
    [ ! -e "$rules_state" ]
    check "the rules scenario starts with no state file" $?
    switch ${rulesActivation} "$rules_settings" "$rules_state" ravnixAntigravitySettings
    rc=$?
    [ "$rc" = 0 ] &&
      [ "$(jq -c .permissions.allow "$rules_settings")" = '["command(user-before)","write_file(/home/alice/Git)","command(ravnix-keep)","command(ravnix-drop)"]' ]
    check "the first switch with no state file keeps the user rule and adds ravnix's" $?
    [ -f "$rules_state" ] && [ "$(stat -c %a "$rules_state")" = 600 ] && jq -e . "$rules_state" >/dev/null
    check "the state file is written with mode 600" $?

    jq '.permissions.allow += ["command(user-after)"]' "$rules_settings" >tmp.json && mv tmp.json "$rules_settings"
    switch ${rulesActivation} "$rules_settings" "$rules_state" ravnixAntigravitySettings
    [ $? = 0 ] &&
      [ "$(jq -c .permissions.allow "$rules_settings")" = '["command(user-before)","command(user-after)","write_file(/home/alice/Git)","command(ravnix-keep)","command(ravnix-drop)"]' ]
    check "a user rule added between two switches survives in the user's order" $?

    cp "$rules_settings" rules-before.json
    switch ${rulesActivation} "$rules_settings" "$rules_state" ravnixAntigravitySettings
    [ $? = 0 ] && cmp -s "$rules_settings" rules-before.json
    check "a second identical switch with rules changes nothing" $?

    switch ${keptActivation} "$rules_settings" "$rules_state" ravnixAntigravitySettings
    [ $? = 0 ] &&
      [ "$(jq -c .permissions.allow "$rules_settings")" = '["command(user-before)","command(user-after)","write_file(/home/alice/Git)","command(ravnix-keep)"]' ]
    check "a ravnix rule dropped from the declaration is removed while the user's rules stay" $?

    # Off: what the state file says ravnix wrote goes where the file still
    # holds ravnix's value, rules by rule and keys only when unchanged.
    off_state=$PWD/state/off.json
    off_settings=$PWD/off-settings.json
    cat >"$off_settings" <<'EOF'
    {"foo":"mine","colorScheme":"dark","permissions":{"allow":["command(user-rule)"],"deny":["command(user-deny)"]}}
    EOF
    switch ${rulesActivation} "$off_settings" "$off_state" ravnixAntigravitySettings
    rc=$?
    [ "$rc" = 0 ] &&
      [ "$(jq -r .colorScheme "$off_settings")" = terminal ] &&
      [ "$(jq -c .permissions.allow "$off_settings")" = '["command(user-rule)","write_file(/home/alice/Git)","command(ravnix-keep)","command(ravnix-drop)"]' ]
    check "the off scenario starts with a switch that adds ravnix's rules and defaults" $?
    jq '.colorScheme = "dark"' "$off_settings" >tmp.json && mv tmp.json "$off_settings"
    switch ${offActivation} "$off_settings" "$off_state" ravnixAntigravitySettings
    rc=$?
    [ "$rc" = 0 ] &&
      jq -e '.foo == "mine" and .colorScheme == "dark"
        and (has("toolPermission") | not)
        and .permissions.allow == ["command(user-rule)"]
        and .permissions.deny == ["command(user-deny)"]
        and (.permissions | has("ask") | not)' "$off_settings" >/dev/null &&
      [ ! -e "$off_state" ]
    check "with the module off ravnix's rules and defaults go, the user's rule and changed key stay, and the state file is deleted" $?

    # Off keeps values the user chose, byte for byte.
    kept_state=$PWD/state/kept.json
    kept_on=$PWD/kept-on.json
    printf '{"foo":"mine"}\n' >"$kept_on"
    switch ${rulesActivation} "$kept_on" "$kept_state" ravnixAntigravitySettings
    [ $? = 0 ]
    cat >off-chosen.json <<'EOF'
    {"foo":"mine","colorScheme":"dark","toolPermission":"request-review"}
    EOF
    cp off-chosen.json before.json
    switch ${offActivation} "$PWD/off-chosen.json" "$kept_state" ravnixAntigravitySettings
    [ $? = 0 ] && cmp -s off-chosen.json before.json && [ ! -e "$kept_state" ]
    check "with the module off values the user chose stay" $?

    # Off with a state file but no settings file makes nothing.
    absent_state=$PWD/state/absent.json
    absent_on=$PWD/absent-on.json
    printf '{}\n' >"$absent_on"
    switch ${rulesActivation} "$absent_on" "$absent_state" ravnixAntigravitySettings
    [ $? = 0 ] && [ -e "$absent_state" ]
    switch ${offActivation} "$PWD/absent/antigravity-cli/settings.json" "$absent_state" ravnixAntigravitySettings
    [ $? = 0 ] && [ ! -e absent ] && [ ! -e "$absent_state" ]
    check "with the module off and no settings file nothing is made, not even the directory" $?

    # A malformed state file counts as no earlier declaration on a switch.
    bad_state=$PWD/state/bad.json
    printf 'not json\n' >"$bad_state"
    bad_settings=$PWD/bad-settings.json
    printf '{"permissions":{"allow":["command(user-x)"]}}\n' >"$bad_settings"
    switch ${rulesActivation} "$bad_settings" "$bad_state" ravnixAntigravitySettings
    [ $? = 0 ] &&
      [ "$(jq -c .permissions.allow "$bad_settings")" = '["command(user-x)","write_file(/home/alice/Git)","command(ravnix-keep)","command(ravnix-drop)"]' ] &&
      jq -e . "$bad_state" >/dev/null &&
      [ "$(stat -c %a "$bad_state")" = 600 ]
    check "a malformed state file on a switch counts as no earlier declaration" $?

    # A malformed settings file still fails the step and stays as it was.
    malformed=$PWD/malformed.json
    printf '{oops\n' >"$malformed"
    cp "$malformed" malformed-before.json
    malformed_state=$PWD/state/malformed.json
    switch ${rulesActivation} "$malformed" "$malformed_state" ravnixAntigravitySettings
    rc=$?
    [ "$rc" != 0 ] && cmp -s "$malformed" malformed-before.json && [ ! -e "$malformed_state" ]
    check "a malformed settings file fails the switch and stays as it was" $?

    [ "$fail" = 0 ] || exit 1
    touch "$out"
  ''
