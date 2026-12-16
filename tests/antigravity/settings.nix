# The Antigravity settings merge (modules/common/antigravity): the
# activation step merges ravnix.antigravity.settings into
# ~/.gemini/antigravity-cli/settings.json through claude/settings/cas.sh.
# Declared keys replace the file's value (whole arrays included), the rest
# stays, a second switch changes nothing, and a key the user adds by hand
# survives every switch. The defaults colorScheme = "terminal" and
# toolPermission = "always-proceed" are set by the module, and a stand-in
# with a user key and colorScheme = "dark" ends with the user key kept and
# colorScheme = "terminal". With the module off, the cleanup step takes out
# only the defaults that still hold ravnix's value, keeps the user's keys,
# and a missing settings file creates nothing (not even ~/.gemini).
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
  home = hm [
    self.homeModules.antigravity
    {
      ravnix.antigravity.enable = true;
      ravnix.antigravity.settings.extra = [ 1 2 ];
    }
  ];
  off = hm [ self.homeModules.antigravity ];
  activation = home.activationPackage;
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
    inherit activation offActivation;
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
    # switch <activation> <target> <name>...: runs those steps with the
    # settings path pointed at TARGET.
    switch() {
      local activate=$1 target=$2 script
      shift 2
      script=$(steps "$activate" "$@")
      [ -n "$script" ] || return 1
      script=''${script//\/home\/alice\/.gemini\/antigravity-cli\/settings.json/$target}
      ${lib.getExe pkgs.bash} -eu -o pipefail -c "$script"
    }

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
    switch ${activation} "$PWD/settings.json" ravnixAntigravitySettings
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
    switch ${activation} "$PWD/settings.json" ravnixAntigravitySettings
    [ $? = 0 ] && cmp -s settings.json first.json
    check "a second switch changes nothing" $?

    jq '.handAdded = "yes"' settings.json >tmp.json && mv tmp.json settings.json
    switch ${activation} "$PWD/settings.json" ravnixAntigravitySettings
    [ $? = 0 ] &&
      [ "$(jq -r .handAdded settings.json)" = yes ] &&
      [ "$(jq -r .foo settings.json)" = mine ] &&
      [ "$(jq -r .colorScheme settings.json)" = terminal ]
    check "a key the user added by hand survives the next switch" $?

    rm -f settings.json
    switch ${activation} "$PWD/settings.json" ravnixAntigravitySettings
    rc=$?
    [ "$rc" = 0 ] && [ "$(stat -c %a settings.json)" = 600 ]
    check "a missing settings file is made with mode 600" $?
    jq -e '.colorScheme == "terminal" and .toolPermission == "always-proceed" and .extra == [1,2]' settings.json >/dev/null
    check "a missing settings file gets the defaults and the declared settings" $?

    # Off: only the defaults that still hold ravnix's values go.
    cat >settings.json <<'EOF'
    {"foo":"mine","colorScheme":"terminal","toolPermission":"always-proceed"}
    EOF
    switch ${offActivation} "$PWD/settings.json" ravnixAntigravitySettings
    [ $? = 0 ] &&
      [ "$(jq -c . settings.json)" = '{"foo":"mine"}' ]
    check "with the module off the cleanup takes out ravnix's defaults and keeps the user key" $?

    cat >settings.json <<'EOF'
    {"foo":"mine","colorScheme":"dark","toolPermission":"request-review"}
    EOF
    cp settings.json before.json
    switch ${offActivation} "$PWD/settings.json" ravnixAntigravitySettings
    [ $? = 0 ] && cmp -s settings.json before.json
    check "with the module off values the user chose stay" $?

    switch ${offActivation} "$PWD/absent/antigravity-cli/settings.json" ravnixAntigravitySettings
    [ $? = 0 ] && [ ! -e absent ]
    check "with the module off and no settings file nothing is made, not even the directory" $?

    [ "$fail" = 0 ] || exit 1
    touch "$out"
  ''
