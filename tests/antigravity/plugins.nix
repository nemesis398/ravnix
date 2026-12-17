# The Antigravity plugins activation (modules/common/antigravity/plugins.nix):
# ravnix.antigravity.plugins is the full list of plugin directories ravnix
# installs into Antigravity with `agy plugin install <path>`, and
# ravnix.antigravity.extraPlugins is installed beside it. The activation keeps
# $XDG_STATE_HOME/ravnix/antigravity-plugins.json (name -> path, mode 0600) of
# what ravnix installed: a listed name is installed over whatever is there (a
# user's GitHub install included) unless the state already maps it to the same
# path and the installed directory exists; a name in the state that is no
# longer listed is uninstalled with `agy plugin uninstall <name>`, or dropped
# without calling agy when its installed directory is already gone; and a
# plugin in neither stays the user's. Installed copies from the read-only store
# are made writable before a reinstall or an uninstall. Every agy call runs
# under a timeout with AGY_CLI_DISABLE_AUTO_UPDATE=1. A failing, hanging or
# missing agy never fails the activation and leaves one line on stderr (the
# journal), carrying agy's last stderr line when there is one. A malformed,
# concatenated or unreadable state file leaves one line and is moved aside to
# <state>.bad. The default list is every galdr marketplace plugin that
# enabledPlugins turns on for Claude. A stand-in agy logs its arguments and
# mimics agy's copy of the read-only tree and its refusal to touch a read-only
# installed copy.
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
  hmWith =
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

  # A Claude-style plugin fixture, and one with the native manifest in
  # .antigravity-plugin.
  plugin =
    name: version:
    pkgs.runCommand "test-plugin-${name}-${version}" { } ''
      mkdir -p "$out/.claude-plugin" "$out/skills/demo"
      printf '{"name":"%s","version":"%s"}\n' ${lib.escapeShellArg name} ${lib.escapeShellArg version} >"$out/.claude-plugin/plugin.json"
      printf '%s\n' ${lib.escapeShellArg version} >"$out/marker"
      printf '%s\n' '# demo' >"$out/skills/demo/SKILL.md"
    '';
  nativePlugin =
    name: version:
    pkgs.runCommand "test-plugin-${name}-${version}" { } ''
      mkdir -p "$out/.antigravity-plugin"
      printf '{"name":"%s","version":"%s"}\n' ${lib.escapeShellArg name} ${lib.escapeShellArg version} >"$out/.antigravity-plugin/plugin.json"
      printf '%s\n' ${lib.escapeShellArg version} >"$out/marker"
    '';

  alpha1 = plugin "alpha" "1";
  alpha2 = plugin "alpha" "2";
  beta = nativePlugin "beta" "1";
  gamma = plugin "gamma" "1";
  broken = pkgs.runCommand "test-plugin-broken" { } ''
    mkdir -p "$out/.claude-plugin"
    printf '{not json\n' >"$out/.claude-plugin/plugin.json"
  '';
  noManifest = pkgs.runCommand "test-plugin-no-manifest" { } ''
    mkdir -p "$out"
  '';

  standInScript = pkgs.writeShellScript "agy-stand-in" ''
    set -u
    log=''${AGY_STANDIN_LOG:?}
    printf '%s\n' "$*" >>"$log"
    if [[ ''${AGY_CLI_DISABLE_AUTO_UPDATE:-} != 1 ]]; then
      printf 'AGY_CLI_DISABLE_AUTO_UPDATE is not 1\n' >&2
      exit 77
    fi
    if [[ ''${AGY_STANDIN_HANG:-0} == 1 ]]; then
      exec sleep 300
    fi
    if [[ ''${AGY_STANDIN_FAIL_ALL:-0} == 1 ]]; then
      printf 'simulated failure: first line\nsimulated failure: last line\n' >&2
      exit 7
    fi
    if [[ ''${1:-} != plugin ]]; then
      printf 'unexpected agy call: %s\n' "$*" >&2
      exit 64
    fi
    sub=''${2:-}
    arg=''${3:-}
    case $sub in
      install)
        name=
        for m in "$arg/.antigravity-plugin/plugin.json" "$arg/.claude-plugin/plugin.json" "$arg/plugin.json"; do
          if [[ -f $m ]]; then
            name=$(jq -r '.name // empty' "$m" 2>/dev/null) || name=
          fi
          [[ -n $name ]] && break
        done
        if [[ -z $name ]]; then
          printf 'no plugin name in %s\n' "$arg" >&2
          exit 8
        fi
        if [[ ''${AGY_STANDIN_FAIL_NAME:-} == "$name" ]]; then
          printf 'simulated failure for %s: first line\nsimulated failure for %s: last line\n' "$name" "$name" >&2
          exit 9
        fi
        dest=''${AGY_STANDIN_PLUGINS_DIR:?}/$name
        if [[ -e $dest ]]; then
          if find "$dest" \( -type f ! -perm -u+w -o -type d ! -perm -u+w \) -print -quit | grep -q .; then
            printf 'cannot replace read-only tree %s\n' "$dest" >&2
            exit 13
          fi
          rm -rf -- "$dest"
        fi
        mkdir -p "''${AGY_STANDIN_PLUGINS_DIR:?}"
        cp -r -- "$arg" "$dest"
        # agy copies from the read-only store, so its installed copy stays
        # read-only.
        chmod -R a-w -- "$dest"
        ;;
      uninstall)
        dest=''${AGY_STANDIN_PLUGINS_DIR:?}/$arg
        if [[ ! -e $dest ]]; then
          printf 'Plugin %s is not installed.\n' "$arg" >&2
          exit 3
        fi
        if find "$dest" \( -type f ! -perm -u+w -o -type d ! -perm -u+w \) -print -quit | grep -q .; then
          printf 'cannot remove read-only tree %s\n' "$dest" >&2
          exit 13
        fi
        rm -rf -- "$dest"
        ;;
      *)
        printf 'unexpected plugin subcommand: %s\n' "$sub" >&2
        exit 64
        ;;
    esac
  '';
  standIn = pkgs.runCommand "agy-stand-in-package" { meta.mainProgram = "agy"; } ''
    mkdir -p "$out/bin"
    cp ${standInScript} "$out/bin/agy"
    chmod +x "$out/bin/agy"
  '';
  missingAgy = pkgs.runCommand "agy-missing-package" { meta.mainProgram = "agy"; } ''
    mkdir -p "$out"
  '';

  mkHome =
    plugins: package:
    hmWith [
      self.homeModules.antigravity
      {
        ravnix.antigravity.enable = true;
        ravnix.antigravity.plugins = plugins;
        ravnix.antigravity.package = package;
      }
    ];

  homeA = mkHome [
    "${alpha1}"
    "${beta}"
  ] standIn;
  homeB = mkHome [
    "${alpha2}"
    "${beta}"
  ] standIn;
  homeC = mkHome [ "${alpha2}" ] standIn;
  homeAlpha = mkHome [ "${alpha1}" ] standIn;
  homeEmpty = mkHome [ ] standIn;
  homeOff = hmWith [
    self.homeModules.antigravity
    {
      ravnix.antigravity.enable = false;
      # Off must not use the configured package; the step finds agy on PATH.
      ravnix.antigravity.package = missingAgy;
    }
  ];
  homeBad = mkHome [
    "${broken}"
    "${noManifest}"
    "/nix/store/ravnix-plugin-does-not-exist"
    "${gamma}"
  ] standIn;
  homeDup = mkHome [
    "${alpha1}"
    "${alpha2}"
  ] standIn;
  homeMissing = mkHome [ "${alpha1}" ] missingAgy;

  activationA = homeA.activationPackage;
  activationB = homeB.activationPackage;
  activationC = homeC.activationPackage;
  activationAlpha = homeAlpha.activationPackage;
  activationEmpty = homeEmpty.activationPackage;
  activationOff = homeOff.activationPackage;
  activationBad = homeBad.activationPackage;
  activationDup = homeDup.activationPackage;
  activationMissing = homeMissing.activationPackage;

  # The default list: the marketplace plugins enabledPlugins turns on for
  # Claude. claude-galdr enables the template's eleven.
  homeDefault = hmWith [
    self.homeModules.claude-code
    self.homeModules.antigravity
    {
      ravnix.claude.galdr.enable = true;
      ravnix.antigravity.enable = true;
      ravnix.antigravity.package = standIn;
    }
  ];
  homeCustom = hmWith [
    self.homeModules.claude-code
    self.homeModules.antigravity
    {
      ravnix.claude.galdr.enable = true;
      ravnix.antigravity.enable = true;
      ravnix.antigravity.package = standIn;
      ravnix.antigravity.plugins = [ "${gamma}" ];
    }
  ];
  homeExtra = hmWith [
    self.homeModules.claude-code
    self.homeModules.antigravity
    {
      ravnix.claude.galdr.enable = true;
      ravnix.antigravity.enable = true;
      ravnix.antigravity.package = standIn;
      ravnix.antigravity.extraPlugins = [ "${gamma}" ];
    }
  ];
  activationExtra = homeExtra.activationPackage;

  # A package without meta.mainProgram, as tests/workbench/antigravity-update
  # sets: the step must still evaluate and name the package's bin/agy, which
  # the step's own check then finds missing and skips.
  homeNoMain = hmWith [
    self.homeModules.antigravity
    {
      ravnix.antigravity.enable = true;
      ravnix.antigravity.package = pkgs.coreutils;
    }
  ];
  noMainStep = builtins.tryEval (
    builtins.deepSeq homeNoMain.config.home.activation.ravnixAntigravityPlugins.data
      homeNoMain.config.home.activation.ravnixAntigravityPlugins.data
  );
  noMainOk =
    if
      noMainStep.success
      && lib.hasInfix (builtins.unsafeDiscardStringContext "${pkgs.coreutils}/bin/agy") (
        builtins.unsafeDiscardStringContext noMainStep.value
      )
    then
      "1"
    else
      "0";
  store = self.packages.${system}.galdr-marketplace;
  defaultNames = [
    "galdr"
    "lead"
    "prose"
    "conventional-commits"
    "handoff"
    "journal"
    "ai-memory"
    "mimir"
    "simplify-changes"
    "conscience"
    "obsidian"
  ];
  effectiveDefaultNames = lib.filter (name: lib.elem name defaultNames) store.plugins;
  expectedDefault = map (name: "${store}/plugins/${name}") effectiveDefaultNames;
  defaultPluginsJson = builtins.toJSON homeDefault.config.ravnix.antigravity.plugins;
  expectedDefaultJson = builtins.toJSON expectedDefault;
  customPluginsJson = builtins.toJSON homeCustom.config.ravnix.antigravity.plugins;
  expectedCustomJson = builtins.toJSON [ "${gamma}" ];
  extraPluginsJson = builtins.toJSON homeExtra.config.ravnix.antigravity.extraPlugins;
  extraSetPluginsJson = builtins.toJSON homeExtra.config.ravnix.antigravity.plugins;
  defaultNamesJson = builtins.toJSON effectiveDefaultNames;

  # The off case beside a host shape whose pkgs refuses unfree packages:
  # evaluating the plugins activation step must not force the cli package.
  hostModules = import ../flake/helpers/host-modules.nix { inherit lib; };
  hostOff = inputs.nixpkgs.lib.nixosSystem {
    inherit system;
    modules = hostModules ++ [ self.nixosModules.server ];
  };
  hostOffUser = hostOff.config.ravnix.user.username;
  hostOffHome = hostOff.config.home-manager.users.${hostOffUser};
  hostOffStep = hostOffHome.home.activation.ravnixAntigravityPlugins or { data = ""; };
  hostOffStepEval = builtins.tryEval (builtins.deepSeq hostOffStep.data true);
  refusesCli = !(builtins.tryEval (
    builtins.deepSeq hostOff.pkgs.ravnix.antigravity-cli.drvPath true
  )).success;
  offHostOk =
    if
      hostOff.config.ravnix.antigravity.enable == false
      && hostOffStepEval.success
      && refusesCli
    then
      "1"
    else
      "0";

  pluginsPath = "/home/alice/.gemini/config/plugins";
  pluginDataPath = "/home/alice/.gemini/config/plugin_data";
  statePath = "${homeA.config.xdg.stateHome}/ravnix/antigravity-plugins.json";
  pluginsPattern = lib.replaceStrings [ "/" ] [ "\\/" ] pluginsPath;
  pluginDataPattern = lib.replaceStrings [ "/" ] [ "\\/" ] pluginDataPath;
  statePattern = lib.replaceStrings [ "/" ] [ "\\/" ] statePath;
  standInBin = "${standIn}/bin";
in
pkgs.runCommand "antigravity-plugins"
  {
    nativeBuildInputs = [
      pkgs.bash
      pkgs.coreutils
      pkgs.diffutils
      pkgs.findutils
      pkgs.gnugrep
      pkgs.jq
    ];
    inherit
      activationA
      activationB
      activationC
      activationAlpha
      activationEmpty
      activationOff
      activationBad
      activationDup
      activationMissing
      activationExtra
      defaultPluginsJson
      expectedDefaultJson
      customPluginsJson
      expectedCustomJson
      extraPluginsJson
      extraSetPluginsJson
      defaultNamesJson
      offHostOk
      noMainOk
      standInBin
      ;
    alpha1Path = "${alpha1}";
    alpha2Path = "${alpha2}";
    betaPath = "${beta}";
    gammaPath = "${gamma}";
    storePath = "${store}";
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
      echo 'warnEcho() { echo "warning: $*" >&2; }'
      for name; do
        awk -v s="$name" '
          $0 == "_iNote \"Activating %s\" \"" s "\"" { on = 1; next }
          on && /^_iNote "Activating %s"/ { exit }
          on' "$activate"
      done
    }
    # switch <activation> <targethome> <statefile> <name>...: runs those steps
    # with the Antigravity plugin paths and state file pointed under the work
    # directory.
    switch() {
      local activate=$1 targethome=$2 statefile=$3 script
      shift 3
      script=$(steps "$activate" "$@")
      [ -n "$script" ] || return 1
      script=''${script//${pluginsPattern}/$targethome/.gemini/config/plugins}
      script=''${script//${pluginDataPattern}/$targethome/.gemini/config/plugin_data}
      script=''${script//${statePattern}/$statefile}
      timeout "''${SWITCH_TIMEOUT:-120}" ${lib.getExe pkgs.bash} -eu -o pipefail -c "$script"
    }
    # writable_tree <dir>: the tree has no entry the owner cannot write.
    writable_tree() {
      [ -z "$(find "$1" \( -type f ! -perm -u+w -o -type d ! -perm -u+w \) -print -quit)" ]
    }
    # read_only_tree <dir>: every file and directory in the tree lacks the
    # owner write bit (the stand-in's copy of the read-only store).
    read_only_tree() {
      [ -z "$(find "$1" \( -type f -perm -u+w -o -type d -perm -u+w \) -print -quit)" ]
    }

    [ "$defaultPluginsJson" = "$expectedDefaultJson" ]
    check "the default list is every galdr plugin that enabledPlugins turns on for Claude" $?
    [ "$customPluginsJson" = "$expectedCustomJson" ]
    check "an explicit ravnix.antigravity.plugins list replaces the default list" $?
    [ "$extraPluginsJson" = "$expectedCustomJson" ]
    check "ravnix.antigravity.extraPlugins holds the extra paths" $?
    [ "$extraSetPluginsJson" = "$expectedDefaultJson" ]
    check "setting extraPlugins leaves the default ravnix.antigravity.plugins list" $?
    [ "$offHostOk" = 1 ]
    check "with Antigravity off beside nixosModules.server the activation step evaluates with pkgs refusing unfree" $?
    [ "$noMainOk" = 1 ]
    check "a package without meta.mainProgram evaluates and the step names its bin/agy" $?

    # 0. extraPlugins installs gamma beside every default galdr plugin.
    extra_home=$PWD/work/extra/home
    extra_state=$PWD/work/extra/state.json
    extra_log=$PWD/work/extra/agy.log
    mkdir -p "$extra_home" "$PWD/work/extra"
    : >"$extra_log"
    AGY_STANDIN_LOG=$extra_log AGY_STANDIN_PLUGINS_DIR=$extra_home/.gemini/config/plugins \
      switch ${activationExtra} "$extra_home" "$extra_state" ravnixAntigravityPlugins 2>work/extra.err
    rc=$?
    ok=0
    if [ "$rc" = 0 ] && [ ! -s work/extra.err ] &&
      [ "$(cat "$extra_home/.gemini/config/plugins/gamma/marker")" = 1 ] &&
      jq -e --arg g "$gammaPath" --arg store "$storePath" --argjson names "$defaultNamesJson" '
        . as $s
        | $s.gamma == $g
          and (($s | keys | length) == (($names | length) + 1))
          and ([ $names[] as $n | $s[$n] == "\($store)/plugins/\($n)" ] | all)
      ' "$extra_state" >/dev/null; then
      ok=1
    fi
    [ "$ok" = 1 ]
    check "an extraPlugins entry is installed beside every default galdr plugin" $?

    mkdir -p work/home/.gemini/config/plugins work/home/.gemini/config/plugin_data work/state
    home_dir=$PWD/work/home
    plugins_dir=$home_dir/.gemini/config/plugins
    state_file=$PWD/work/state/antigravity-plugins.json
    agy_log=$PWD/work/agy.log

    # A user plugin and a plugin installed from GitHub (writable) under a
    # name ravnix also lists.
    mkdir -p "$plugins_dir/mine" "$plugins_dir/alpha" "$home_dir/.gemini/config/plugin_data/alpha"
    printf 'mine\n' >"$plugins_dir/mine/marker"
    printf 'github\n' >"$plugins_dir/alpha/marker"
    printf 'data\n' >"$home_dir/.gemini/config/plugin_data/alpha/data"
    chmod 444 "$home_dir/.gemini/config/plugin_data/alpha/data"
    chmod 555 "$home_dir/.gemini/config/plugin_data/alpha"

    export AGY_STANDIN_LOG=$agy_log
    export AGY_STANDIN_PLUGINS_DIR=$plugins_dir
    unset AGY_STANDIN_FAIL_ALL AGY_STANDIN_FAIL_NAME AGY_STANDIN_HANG

    # 1. First switch: install alpha and beta over the GitHub copy of alpha;
    # keep the user's plugin.
    : >"$agy_log"
    switch ${activationA} "$home_dir" "$state_file" ravnixAntigravityPlugins 2>work/err
    rc=$?
    [ "$rc" = 0 ]
    check "the first switch exits 0" $?
    [ "$(cat "$agy_log")" = "plugin install $alpha1Path
plugin install $betaPath" ]
    check "the first switch runs agy plugin install for each listed plugin in order" $?
    [ ! -s work/err ]
    check "a clean switch writes nothing to stderr" $?
    [ "$(cat "$plugins_dir/alpha/marker")" = 1 ] && read_only_tree "$plugins_dir/alpha"
    check "alpha is installed over the user's GitHub copy and the installed tree is read-only" $?
    [ "$(cat "$plugins_dir/beta/marker")" = 1 ]
    check "a plugin with the native manifest is installed and named from it" $?
    [ "$(cat "$plugins_dir/mine/marker")" = mine ]
    check "a plugin ravnix does not list and does not own stays" $?
    [ -f "$state_file" ] && [ "$(stat -c %a "$state_file")" = 600 ]
    check "the state file is written with mode 600" $?
    jq -e --arg a "$alpha1Path" --arg b "$betaPath" '
      length == 2 and .alpha == $a and .beta == $b' "$state_file" >/dev/null
    check "the state file records the installed names and their store paths" $?
    writable_tree "$home_dir/.gemini/config/plugin_data/alpha"
    check "the installed plugin_data tree is made writable too" $?

    # 2. A second switch with the same list installs nothing, so agy panes
    # keep the trees they loaded.
    cp "$state_file" work/state-before.json
    : >"$agy_log"
    switch ${activationA} "$home_dir" "$state_file" ravnixAntigravityPlugins 2>work/err
    rc=$?
    [ "$rc" = 0 ] && [ ! -s "$agy_log" ] && [ ! -s work/err ] &&
      [ "$(cat "$plugins_dir/alpha/marker")" = 1 ]
    check "a second switch with the same list calls no agy plugin install" $?
    cmp -s "$state_file" work/state-before.json
    check "a second switch with the same list leaves the state file unchanged" $?

    # 3. A changed store path reinstalls that plugin; the unchanged one stays.
    : >"$agy_log"
    switch ${activationB} "$home_dir" "$state_file" ravnixAntigravityPlugins 2>work/err
    rc=$?
    [ "$rc" = 0 ] && [ "$(cat "$agy_log")" = "plugin install $alpha2Path" ] &&
      [ "$(cat "$plugins_dir/alpha/marker")" = 2 ]
    check "a changed store path is installed over the old read-only copy and the unchanged one is skipped" $?
    jq -e --arg a "$alpha2Path" --arg b "$betaPath" '
      length == 2 and .alpha == $a and .beta == $b' "$state_file" >/dev/null
    check "the state file records the new store path" $?

    # 4. A plugin dropped from the list is uninstalled; the user's plugin
    # stays.
    : >"$agy_log"
    switch ${activationC} "$home_dir" "$state_file" ravnixAntigravityPlugins 2>work/err
    rc=$?
    [ "$rc" = 0 ] && [ ! -e "$plugins_dir/beta" ] &&
      [ "$(cat "$agy_log")" = "plugin uninstall beta" ]
    check "a plugin dropped from the list is uninstalled through agy" $?
    [ "$(cat "$plugins_dir/alpha/marker")" = 2 ] && [ "$(cat "$plugins_dir/mine/marker")" = mine ]
    check "the remaining listed plugin and the user's plugin stay" $?
    jq -e --arg a "$alpha2Path" 'length == 1 and .alpha == $a' "$state_file" >/dev/null
    check "the state file drops the uninstalled name" $?

    # 5. With Antigravity off, the step finds agy on PATH, uninstalls what
    # ravnix installed and removes the state file; the user's plugin stays.
    : >"$agy_log"
    saved_path=$PATH
    PATH=${standInBin}:$PATH
    switch ${activationOff} "$home_dir" "$state_file" ravnixAntigravityPlugins 2>work/err
    rc=$?
    PATH=$saved_path
    [ "$rc" = 0 ] && [ ! -e "$plugins_dir/alpha" ] &&
      [ "$(cat "$agy_log")" = "plugin uninstall alpha" ] &&
      [ ! -e "$state_file" ]
    check "with Antigravity off ravnix's remaining plugin is found on PATH, uninstalled and the state file removed" $?
    [ -d "$plugins_dir/mine" ] && [ "$(cat "$plugins_dir/mine/marker")" = mine ]
    check "with Antigravity off a plugin ravnix never owned stays" $?

    # 5b. With Antigravity off and no agy on PATH, the step does nothing.
    off_home=$PWD/work/offnone/home
    off_state=$PWD/work/offnone/state.json
    mkdir -p "$off_home/.gemini/config/plugins/alpha" "$PWD/work/offnone"
    printf '{"alpha":"%s"}\n' "$alpha1Path" >"$off_state"
    printf 'kept\n' >"$off_home/.gemini/config/plugins/alpha/marker"
    switch ${activationOff} "$off_home" "$off_state" ravnixAntigravityPlugins 2>work/offnone.err
    rc=$?
    [ "$rc" = 0 ] && [ ! -s work/offnone.err ] &&
      grep -q "\"alpha\":\"$alpha1Path\"" "$off_state" &&
      [ "$(cat "$off_home/.gemini/config/plugins/alpha/marker")" = kept ]
    check "with Antigravity off and no agy on PATH the step does nothing" $?

    # 6. A failing agy for one plugin does not fail the activation: one line
    # on stderr with agy's last stderr line, the other plugin is installed and
    # recorded.
    fail_home=$PWD/work/fail/home
    fail_state=$PWD/work/fail/state.json
    fail_log=$PWD/work/fail/agy.log
    mkdir -p "$fail_home" "$PWD/work/fail"
    : >"$fail_log"
    AGY_STANDIN_LOG=$fail_log AGY_STANDIN_PLUGINS_DIR=$fail_home/.gemini/config/plugins \
      AGY_STANDIN_FAIL_NAME=alpha \
      switch ${activationA} "$fail_home" "$fail_state" ravnixAntigravityPlugins 2>work/fail.err
    rc=$?
    [ "$rc" = 0 ]
    check "a failing agy plugin install does not fail the activation" $?
    [ "$(wc -l <work/fail.err)" = 1 ] && grep -q 'alpha' work/fail.err &&
      grep -q 'simulated failure for alpha: last line' work/fail.err &&
      ! grep -q 'first line' work/fail.err
    check "a failed install leaves one line on stderr naming the plugin and agy's last stderr line" $?
    [ -d "$fail_home/.gemini/config/plugins/beta" ] && [ ! -e "$fail_home/.gemini/config/plugins/alpha" ]
    check "the other plugin is installed and the failed one is not" $?
    jq -e --arg b "$betaPath" 'length == 1 and .beta == $b' "$fail_state" >/dev/null
    check "the failed plugin is not recorded in the state file" $?

    # 7. A missing agy does not fail the activation and writes one line.
    miss_home=$PWD/work/miss/home
    miss_state=$PWD/work/miss/state.json
    mkdir -p "$miss_home" "$PWD/work/miss"
    miss_log=$PWD/work/miss/agy.log
    : >"$miss_log"
    AGY_STANDIN_LOG=$miss_log \
      switch ${activationMissing} "$miss_home" "$miss_state" ravnixAntigravityPlugins 2>work/miss.err
    rc=$?
    [ "$rc" = 0 ] && [ "$(wc -l <work/miss.err)" = 1 ] && grep -qi 'missing' work/miss.err &&
      [ ! -e "$miss_state" ] && [ ! -e "$miss_home/.gemini/config/plugins" ]
    check "a missing agy leaves one line and does not fail the activation" $?

    # 8. Broken plugin directories are skipped with one line each; the sound
    # plugin still installs.
    bad_home=$PWD/work/bad/home
    bad_state=$PWD/work/bad/state.json
    bad_log=$PWD/work/bad/agy.log
    mkdir -p "$bad_home" "$PWD/work/bad"
    : >"$bad_log"
    AGY_STANDIN_LOG=$bad_log AGY_STANDIN_PLUGINS_DIR=$bad_home/.gemini/config/plugins \
      switch ${activationBad} "$bad_home" "$bad_state" ravnixAntigravityPlugins 2>work/bad.err
    rc=$?
    [ "$rc" = 0 ] && [ "$(wc -l <work/bad.err)" = 3 ] &&
      [ "$(cat "$bad_log")" = "plugin install $gammaPath" ]
    check "a broken manifest, a missing manifest and a missing directory each leave one line and are skipped" $?
    jq -e --arg g "$gammaPath" 'length == 1 and .gamma == $g' "$bad_state" >/dev/null
    check "the sound plugin is installed and the broken ones are not recorded" $?

    # 9. A duplicate plugin name is installed once, first path wins.
    dup_home=$PWD/work/dup/home
    dup_state=$PWD/work/dup/state.json
    dup_log=$PWD/work/dup/agy.log
    mkdir -p "$dup_home" "$PWD/work/dup"
    : >"$dup_log"
    AGY_STANDIN_LOG=$dup_log AGY_STANDIN_PLUGINS_DIR=$dup_home/.gemini/config/plugins \
      switch ${activationDup} "$dup_home" "$dup_state" ravnixAntigravityPlugins 2>work/dup.err
    rc=$?
    [ "$rc" = 0 ] && [ "$(wc -l <work/dup.err)" = 1 ] &&
      [ "$(cat "$dup_log")" = "plugin install $alpha1Path" ] &&
      [ "$(cat "$dup_home/.gemini/config/plugins/alpha/marker")" = 1 ]
    check "a duplicate plugin name installs the first path once and warns once" $?
    jq -e --arg a "$alpha1Path" 'length == 1 and .alpha == $a' "$dup_state" >/dev/null
    check "the duplicate name is recorded with the first path" $?

    # 10. A malformed, concatenated or unreadable state file leaves one line
    # and is moved aside to .bad, then a fresh state file is written.
    for kind in malformed concatenated unreadable; do
      sh_home=$PWD/work/state-$kind/home
      sh_state=$PWD/work/state-$kind/state.json
      sh_log=$PWD/work/state-$kind/agy.log
      mkdir -p "$sh_home" "$PWD/work/state-$kind"
      case $kind in
        malformed) printf 'not json\n' >"$sh_state" ;;
        concatenated)
          printf '{"alpha":"%s"}\n{"beta":"%s"}\n' "$alpha1Path" "$betaPath" >"$sh_state"
          ;;
        unreadable)
          printf '{"alpha":"%s"}\n' "$alpha1Path" >"$sh_state"
          cp "$sh_state" "work/state-$kind.orig"
          chmod 000 "$sh_state"
          ;;
      esac
      if [ "$kind" != unreadable ]; then cp "$sh_state" "work/state-$kind.orig"; fi
      : >"$sh_log"
      AGY_STANDIN_LOG=$sh_log AGY_STANDIN_PLUGINS_DIR=$sh_home/.gemini/config/plugins \
        switch ${activationC} "$sh_home" "$sh_state" ravnixAntigravityPlugins 2>"work/state-$kind.err"
      rc=$?
      bad_same=1
      if [ "$kind" = unreadable ]; then
        chmod 600 "$sh_state.bad" 2>/dev/null || bad_same=0
      fi
      cmp -s "$sh_state.bad" "work/state-$kind.orig" || bad_same=0
      [ "$rc" = 0 ] && [ "$(wc -l <"work/state-$kind.err")" = 1 ] &&
        grep -qi 'state' "work/state-$kind.err" &&
        [ "$bad_same" = 1 ] &&
        [ "$(cat "$sh_log")" = "plugin install $alpha2Path" ] &&
        jq -e --arg a "$alpha2Path" 'length == 1 and .alpha == $a' "$sh_state" >/dev/null
      check "a $kind state file leaves one line and is moved aside to .bad" $?
    done

    # 11. An uninstall of a recorded name whose installed directory is absent
    # drops the entry without calling agy.
    abs_home=$PWD/work/absent/home
    abs_state=$PWD/work/absent/state.json
    abs_log=$PWD/work/absent/agy.log
    mkdir -p "$abs_home" "$PWD/work/absent"
    printf '{"ghost":"/nix/store/ravnix-ghost-plugin"}\n' >"$abs_state"
    : >"$abs_log"
    AGY_STANDIN_LOG=$abs_log AGY_STANDIN_PLUGINS_DIR=$abs_home/.gemini/config/plugins \
      switch ${activationEmpty} "$abs_home" "$abs_state" ravnixAntigravityPlugins 2>work/absent.err
    rc=$?
    [ "$rc" = 0 ] && [ ! -s work/absent.err ] && [ ! -s "$abs_log" ] && [ ! -e "$abs_state" ]
    check "an absent installed directory drops the recorded entry without calling agy" $?

    # 12. A failed uninstall of a recorded name keeps its entry and reports
    # agy's last stderr line.
    unfail_home=$PWD/work/unfail/home
    unfail_state=$PWD/work/unfail/state.json
    unfail_log=$PWD/work/unfail/agy.log
    mkdir -p "$unfail_home" "$PWD/work/unfail"
    : >"$unfail_log"
    AGY_STANDIN_LOG=$unfail_log AGY_STANDIN_PLUGINS_DIR=$unfail_home/.gemini/config/plugins \
      switch ${activationAlpha} "$unfail_home" "$unfail_state" ravnixAntigravityPlugins 2>work/unfail0.err
    rc=$?
    [ "$rc" = 0 ] && [ -f "$unfail_state" ]
    check "the setup switch installs alpha before the failed uninstall" $?
    : >"$unfail_log"
    AGY_STANDIN_LOG=$unfail_log AGY_STANDIN_PLUGINS_DIR=$unfail_home/.gemini/config/plugins \
      AGY_STANDIN_FAIL_ALL=1 \
      switch ${activationEmpty} "$unfail_home" "$unfail_state" ravnixAntigravityPlugins 2>work/unfail.err
    rc=$?
    [ "$rc" = 0 ] && [ "$(wc -l <work/unfail.err)" = 1 ] &&
      grep -q 'uninstall alpha' work/unfail.err &&
      grep -q 'simulated failure: last line' work/unfail.err &&
      ! grep -q 'first line' work/unfail.err &&
      [ "$(cat "$unfail_log")" = "plugin uninstall alpha" ] &&
      jq -e --arg a "$alpha1Path" 'length == 1 and .alpha == $a' "$unfail_state" >/dev/null &&
      [ -d "$unfail_home/.gemini/config/plugins/alpha" ]
    check "a failed uninstall keeps the entry, leaves the plugin and reports agy's last stderr line" $?

    # 13. A failed reinstall of a recorded name keeps its entry and reports
    # agy's last stderr line.
    refail_home=$PWD/work/refail/home
    refail_state=$PWD/work/refail/state.json
    refail_log=$PWD/work/refail/agy.log
    mkdir -p "$refail_home" "$PWD/work/refail"
    : >"$refail_log"
    AGY_STANDIN_LOG=$refail_log AGY_STANDIN_PLUGINS_DIR=$refail_home/.gemini/config/plugins \
      switch ${activationAlpha} "$refail_home" "$refail_state" ravnixAntigravityPlugins 2>work/refail0.err
    rc=$?
    [ "$rc" = 0 ] && [ -f "$refail_state" ]
    check "the setup switch installs alpha before the failed reinstall" $?
    : >"$refail_log"
    AGY_STANDIN_LOG=$refail_log AGY_STANDIN_PLUGINS_DIR=$refail_home/.gemini/config/plugins \
      AGY_STANDIN_FAIL_ALL=1 \
      switch ${activationC} "$refail_home" "$refail_state" ravnixAntigravityPlugins 2>work/refail.err
    rc=$?
    [ "$rc" = 0 ] && [ "$(wc -l <work/refail.err)" = 1 ] &&
      grep -q 'install alpha' work/refail.err &&
      grep -q 'simulated failure: last line' work/refail.err &&
      ! grep -q 'first line' work/refail.err &&
      [ "$(cat "$refail_log")" = "plugin install $alpha2Path" ] &&
      jq -e --arg a "$alpha1Path" 'length == 1 and .alpha == $a' "$refail_state" >/dev/null &&
      [ "$(cat "$refail_home/.gemini/config/plugins/alpha/marker")" = 1 ]
    check "a failed reinstall keeps the entry, the installed copy and reports agy's last stderr line" $?

    # 14. A hanging agy is cut by the timeout, the switch finishes and leaves
    # one line.
    hang_home=$PWD/work/hang/home
    hang_state=$PWD/work/hang/state.json
    hang_log=$PWD/work/hang/agy.log
    mkdir -p "$hang_home" "$PWD/work/hang"
    : >"$hang_log"
    AGY_STANDIN_LOG=$hang_log AGY_STANDIN_PLUGINS_DIR=$hang_home/.gemini/config/plugins \
      AGY_STANDIN_HANG=1 SWITCH_TIMEOUT=45 \
      switch ${activationAlpha} "$hang_home" "$hang_state" ravnixAntigravityPlugins 2>work/hang.err
    rc=$?
    [ "$rc" = 0 ] && [ "$(wc -l <work/hang.err)" = 1 ] && grep -q 'alpha' work/hang.err &&
      grep -q 'timed out' work/hang.err &&
      [ ! -e "$hang_state" ] &&
      [ ! -e "$hang_home/.gemini/config/plugins/alpha" ]
    check "a hanging agy is cut by the timeout, the switch finishes and leaves one line" $?

    # 15. DRY_RUN writes nothing and calls no agy.
    dry_home=$PWD/work/dry/home
    dry_state=$PWD/work/dry/state.json
    dry_log=$PWD/work/dry/agy.log
    mkdir -p "$dry_home" "$PWD/work/dry"
    : >"$dry_log"
    DRY_RUN=1 AGY_STANDIN_LOG=$dry_log AGY_STANDIN_PLUGINS_DIR=$dry_home/.gemini/config/plugins \
      switch ${activationC} "$dry_home" "$dry_state" ravnixAntigravityPlugins >work/dry.out 2>&1
    rc=$?
    [ "$rc" = 0 ] && [ ! -s "$dry_log" ] && [ ! -e "$dry_state" ] &&
      [ ! -e "$dry_home/.gemini" ] && grep -q 'Would' work/dry.out
    check "DRY_RUN writes nothing, calls no agy and says what it would do" $?

    [ "$fail" = 0 ] || exit 1
    touch "$out"
  ''
