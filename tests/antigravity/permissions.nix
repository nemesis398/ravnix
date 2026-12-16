# The Antigravity permissions module (modules/common/antigravity): the
# default allow, ask and deny lists are Antigravity's own rule syntax with
# absolute paths expanded from config.home.homeDirectory, no rule appears in
# both allow and deny, the settings merge writes the three lists into
# ~/.gemini/antigravity-cli/settings.json, and rules set through
# ravnix.antigravity.permissions are added to the defaults. Off by default,
# the module sets no permissions on the settings. How the rules match is not
# reimplemented here; the live matrix runs in Task 2.4 Step 4.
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

  home = hm [
    self.homeModules.antigravity
    { ravnix.antigravity.enable = true; }
  ];
  config = home.config;
  perms = config.ravnix.antigravity.settings.permissions or null;
  lists =
    if perms == null then
      {
        allow = [ ];
        ask = [ ];
        deny = [ ];
      }
    else
      perms;
  allRules = lists.allow ++ lists.ask ++ lists.deny;
  activation = home.activationPackage;

  added = hm [
    self.homeModules.antigravity
    {
      ravnix.antigravity.enable = true;
      ravnix.antigravity.permissions = {
        allow = [ "read_file(/home/alice/notes)" ];
        ask = [ "command(echo hi)" ];
        deny = [ "command(curl)" ];
      };
    }
  ];
  addedSetting = added.config.ravnix.antigravity.settings.permissions or null;
  addedPerms =
    if addedSetting == null then
      {
        allow = [ ];
        ask = [ ];
        deny = [ ];
      }
    else
      addedSetting;

  off = hm [ self.homeModules.antigravity ];
  offSetsPermissions = (off.config.ravnix.antigravity.settings or { }) ? permissions;

  ruleKinds = "^(command|read_file|write_file|mcp|read_url|execute_url)\\(.+\\)$";
  validRule = r: builtins.match ruleKinds r != null;
  pathArgs = r: builtins.match "^(read_file|write_file)\\((.+)\\)$" r;
  isPathRule = r: pathArgs r != null;
  absolutePath = r: lib.hasPrefix "/" (builtins.elemAt (pathArgs r) 1);

  checks = [
    {
      name = "the module sets permissions in the settings";
      ok = perms != null;
    }
    {
      name = "every default rule matches one of the six rule kinds, on one line";
      ok =
        allRules != [ ]
        && lib.all validRule allRules
        && lib.all (r: !(lib.hasInfix "\n" r)) allRules;
    }
    {
      name = "every read_file and write_file rule names an absolute path, never ~";
      ok =
        lib.all (
          r:
          !(isPathRule r)
          || (absolutePath r && !(lib.hasPrefix "~" r) && !(lib.hasInfix "~" r))
        ) allRules
        && !(lib.any (r: lib.hasInfix "\${HOME}" r) allRules);
    }
    {
      name = "home paths come from config.home.homeDirectory";
      ok =
        lib.elem "write_file(/home/alice/.ssh)" lists.deny
        && lib.elem "write_file(/home/alice/.claude)" lists.deny
        && lib.elem "write_file(/home/alice/.gemini/config)" lists.deny
        && lib.elem "write_file(/home/alice/.gemini/antigravity-cli)" lists.deny
        && lib.elem "read_file(/home/alice/.gemini/antigravity-cli/jetski_state.pbtxt)" lists.deny
        && lib.elem "read_file(/home/alice/.gemini/config/config.json)" lists.deny;
    }
    {
      name = "no rule is both allowed and denied";
      ok =
        lib.all (r: !(lib.elem r lists.deny)) lists.allow
        && lib.all (r: !(lib.elem r addedPerms.deny)) addedPerms.allow;
    }
    {
      name = "the merged settings option holds the three lists";
      ok =
        perms != null
        && perms ? allow
        && perms ? ask
        && perms ? deny
        && lib.isList perms.allow
        && lib.isList perms.ask
        && lib.isList perms.deny;
    }
    {
      name = "ravnix.antigravity.permissions.allow adds to the defaults";
      ok =
        lib.all (r: lib.elem r addedPerms.allow) lists.allow
        && lib.elem "read_file(/home/alice/notes)" addedPerms.allow;
    }
    {
      name = "ravnix.antigravity.permissions.ask adds to the defaults";
      ok =
        lib.all (r: lib.elem r addedPerms.ask) lists.ask
        && lib.elem "command(echo hi)" addedPerms.ask;
    }
    {
      name = "ravnix.antigravity.permissions.deny adds to the defaults";
      ok =
        lib.all (r: lib.elem r addedPerms.deny) lists.deny
        && lib.elem "command(curl)" addedPerms.deny;
    }
    {
      name = "with the module off no permissions are set in the settings";
      ok = !offSetsPermissions;
    }
  ];
  failures = lib.filter (c: !c.ok) checks;
in
if failures != [ ] then
  throw "antigravity-permissions:\n${lib.concatMapStrings (c: "- ${c.name}\n") failures}"
else
  pkgs.runCommand "antigravity-permissions"
    {
      nativeBuildInputs = [
        pkgs.bash
        pkgs.coreutils
        pkgs.diffutils
        pkgs.gnugrep
        pkgs.jq
      ];
      inherit activation;
      wantAllow = builtins.toJSON ([ "command(old)" ] ++ lists.allow);
      wantAsk = builtins.toJSON lists.ask;
      wantDeny = builtins.toJSON lists.deny;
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
      # settings path pointed at TARGET and the state file into this build.
      switch() {
        local activate=$1 target=$2 script
        shift 2
        script=$(steps "$activate" "$@")
        [ -n "$script" ] || return 1
        script=''${script//\/home\/alice\/.gemini\/antigravity-cli\/settings.json/$target}
        script=''${script//\/home\/alice\/.local\/state\/ravnix\/antigravity-settings.json/$PWD/state.json}
        ${lib.getExe pkgs.bash} -eu -o pipefail -c "$script"
      }

      cat >settings.json <<'EOF'
      {
        "foo": "mine",
        "colorScheme": "dark",
        "permissions": { "allow": ["command(old)"], "ask": [], "deny": [] }
      }
      EOF
      chmod 600 settings.json
      switch ${activation} "$PWD/settings.json" ravnixAntigravitySettings
      rc=$?
      [ "$rc" = 0 ] &&
        jq -e --argjson a "$wantAllow" --argjson k "$wantAsk" --argjson d "$wantDeny" \
          '.foo == "mine"
           and .colorScheme == "terminal"
           and .permissions.allow == $a
           and .permissions.ask == $k
           and .permissions.deny == $d' settings.json >/dev/null
      check "the merged settings.json holds the three lists, keeps the user's key and keeps the user's rule" $?

      [ "$fail" = 0 ] || exit 1
      touch "$out"
    ''
