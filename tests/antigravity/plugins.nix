# The Antigravity plugins activation (modules/common/antigravity/plugins.nix):
# ravnix.antigravity.plugins lists the plugin directories ravnix installs into
# Antigravity with `agy plugin install <path>`. The activation keeps
# $XDG_STATE_HOME/ravnix/antigravity-plugins.json (name -> path, mode 0600) of
# what ravnix installed: a listed name is installed over whatever is there
# (a user's GitHub install included), a name in the state that is no longer
# listed is uninstalled with `agy plugin uninstall <name>`, and a plugin in
# neither stays the user's. Installed copies from the read-only store are made
# writable before a reinstall or an uninstall. A failing or missing agy never
# fails the activation and leaves one line on stderr (the journal). The
# default list is every galdr marketplace plugin that enabledPlugins turns on
# for Claude. A stand-in agy logs its arguments and mimics agy's copy of the
# read-only tree and its refusal to touch a read-only installed copy.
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
    if [[ ''${AGY_STANDIN_FAIL_ALL:-0} == 1 ]]; then
      printf 'simulated failure\n' >&2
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
          printf 'simulated failure for %s\n' "$name" >&2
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
  homeOff = hmWith [
    self.homeModules.antigravity
    {
      ravnix.antigravity.enable = false;
      ravnix.antigravity.package = standIn;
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
  expectedDefault = map (name: "${store}/plugins/${name}") (
    lib.filter (name: lib.elem name defaultNames) store.plugins
  );
  defaultPluginsJson = builtins.toJSON homeDefault.config.ravnix.antigravity.plugins;
  expectedDefaultJson = builtins.toJSON expectedDefault;
  customPluginsJson = builtins.toJSON homeCustom.config.ravnix.antigravity.plugins;
  expectedCustomJson = builtins.toJSON [ "${gamma}" ];

  pluginsPath = "/home/alice/.gemini/config/plugins";
  pluginDataPath = "/home/alice/.gemini/config/plugin_data";
  statePath = "${homeA.config.xdg.stateHome}/ravnix/antigravity-plugins.json";
  pluginsPattern = lib.replaceStrings [ "/" ] [ "\\/" ] pluginsPath;
  pluginDataPattern = lib.replaceStrings [ "/" ] [ "\\/" ] pluginDataPath;
  statePattern = lib.replaceStrings [ "/" ] [ "\\/" ] statePath;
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
      activationOff
      activationBad
      activationDup
      activationMissing
      defaultPluginsJson
      expectedDefaultJson
      customPluginsJson
      expectedCustomJson
      ;
    alpha1Path = "${alpha1}";
    alpha2Path = "${alpha2}";
    betaPath = "${beta}";
    gammaPath = "${gamma}";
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
      ${lib.getExe pkgs.bash} -eu -o pipefail -c "$script"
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

    rcs=()
    [ "$defaultPluginsJson" = "$expectedDefaultJson" ]
    check "the default list is every galdr plugin that enabledPlugins turns on for Claude" $?
    [ "$customPluginsJson" = "$expectedCustomJson" ]
    check "an explicit ravnix.antigravity.plugins list replaces the default list" $?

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
    unset AGY_STANDIN_FAIL_ALL AGY_STANDIN_FAIL_NAME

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

    # 2. A second switch reinstalls over the read-only installed copy.
    cp "$state_file" work/state-before.json
    : >"$agy_log"
    switch ${activationA} "$home_dir" "$state_file" ravnixAntigravityPlugins 2>work/err
    rc=$?
    [ "$rc" = 0 ] && [ "$(wc -l <"$agy_log")" = 2 ] && grep -q "plugin install $alpha1Path" "$agy_log" &&
      grep -q "plugin install $betaPath" "$agy_log"
    check "a second switch reinstalls over the read-only installed copies without failing" $?
    cmp -s "$state_file" work/state-before.json
    check "a second switch with the same list leaves the state file unchanged" $?

    # 3. A changed store path reinstalls that plugin.
    : >"$agy_log"
    switch ${activationB} "$home_dir" "$state_file" ravnixAntigravityPlugins 2>work/err
    rc=$?
    [ "$rc" = 0 ] && [ "$(cat "$plugins_dir/alpha/marker")" = 2 ] &&
      grep -q "plugin install $alpha2Path" "$agy_log"
    check "a changed store path is installed over the old read-only copy" $?
    jq -e --arg a "$alpha2Path" --arg b "$betaPath" '
      length == 2 and .alpha == $a and .beta == $b' "$state_file" >/dev/null
    check "the state file records the new store path" $?

    # 4. A plugin dropped from the list is uninstalled; the user's plugin
    # stays.
    : >"$agy_log"
    switch ${activationC} "$home_dir" "$state_file" ravnixAntigravityPlugins 2>work/err
    rc=$?
    [ "$rc" = 0 ] && [ ! -e "$plugins_dir/beta" ] && grep -q '^plugin uninstall beta$' "$agy_log"
    check "a plugin dropped from the list is uninstalled through agy" $?
    [ "$(cat "$plugins_dir/alpha/marker")" = 2 ] && [ "$(cat "$plugins_dir/mine/marker")" = mine ]
    check "the remaining listed plugin and the user's plugin stay" $?
    jq -e --arg a "$alpha2Path" 'length == 1 and .alpha == $a' "$state_file" >/dev/null
    check "the state file drops the uninstalled name" $?

    # 5. With Antigravity off, what ravnix installed is uninstalled and the
    # state file is removed; the user's plugin stays.
    : >"$agy_log"
    switch ${activationOff} "$home_dir" "$state_file" ravnixAntigravityPlugins 2>work/err
    rc=$?
    [ "$rc" = 0 ] && [ ! -e "$plugins_dir/alpha" ] && grep -q '^plugin uninstall alpha$' "$agy_log" &&
      [ ! -e "$state_file" ]
    check "with Antigravity off ravnix's remaining plugin is uninstalled and the state file removed" $?
    [ -d "$plugins_dir/mine" ] && [ "$(cat "$plugins_dir/mine/marker")" = mine ]
    check "with Antigravity off a plugin ravnix never owned stays" $?

    # 6. A failing agy for one plugin does not fail the activation: one line
    # on stderr, the other plugin is still installed and recorded.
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
    [ "$(wc -l <work/fail.err)" = 1 ] && grep -q 'alpha' work/fail.err
    check "a failed install leaves one line on stderr naming the plugin" $?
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

    # 10. A malformed state file counts as empty and is replaced.
    mal_home=$PWD/work/mal/home
    mal_state=$PWD/work/mal/state.json
    mal_log=$PWD/work/mal/agy.log
    mkdir -p "$mal_home" "$PWD/work/mal"
    printf 'not json\n' >"$mal_state"
    : >"$mal_log"
    AGY_STANDIN_LOG=$mal_log AGY_STANDIN_PLUGINS_DIR=$mal_home/.gemini/config/plugins \
      switch ${activationC} "$mal_home" "$mal_state" ravnixAntigravityPlugins 2>work/mal.err
    rc=$?
    [ "$rc" = 0 ] && [ "$(cat "$mal_log")" = "plugin install $alpha2Path" ] &&
      jq -e --arg a "$alpha2Path" 'length == 1 and .alpha == $a' "$mal_state" >/dev/null
    check "a malformed state file is treated as empty and replaced" $?

    # 11. DRY_RUN writes nothing and calls no agy.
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
