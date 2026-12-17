# Antigravity plugins from the store (ravnix.antigravity.plugins): each listed
# plugin directory is installed with `agy plugin install <path>`, at every
# switch, over whatever is there. A plugin ravnix installed that is no longer
# listed is removed with `agy plugin uninstall <name>`. The state file
# $XDG_STATE_HOME/ravnix/antigravity-plugins.json (mode 0600) maps each name
# ravnix installed to its store path and decides only removals: a plugin in
# neither the list nor the state is the user's and stays, and a name in the
# list belongs to ravnix even when the user installed it from GitHub before.
#
# Why the installed tree is made writable first: agy copies a plugin from the
# read-only store, so the installed copy under ~/.gemini/config/plugins/<name>
# can hold read-only files and directories. A reinstall or an uninstall then
# fails on them, so the activation runs chmod -R u+w on that tree (and on
# ~/.gemini/config/plugin_data/<name>, when it exists) before calling agy.
#
# Why a failing or missing agy never fails the activation: the switch must
# not break because agy is absent, fails, or has no usable login. The step
# leaves one line on stderr, which is the journal, and records only the
# installs that succeeded. A failed install of a new plugin leaves it out of
# the state; a failed install or uninstall of a name already in the state
# keeps its old entry so the next switch retries it.
#
# The plugin name comes from the plugin's own manifest, in the order agy
# looks: .antigravity-plugin/plugin.json, .gemini-plugin/plugin.json,
# plugin.json, then .claude-plugin/plugin.json (Claude Code's plugin shape,
# which agy installs as it is).
#
# Off: the step stays in place with an empty list, so turning Antigravity off
# uninstalls what ravnix installed and removes the state file; a plugin ravnix
# never recorded is left alone, and with no state file nothing is created.
# DRY_RUN prints what it would do and writes nothing.
{ self }:
{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.ravnix.antigravity;
  json = pkgs.formats.json { };

  home = config.home.homeDirectory;
  geminiDir = "${home}/.gemini";
  pluginsDir = "${geminiDir}/config/plugins";
  pluginDataDir = "${geminiDir}/config/plugin_data";
  stateFile = "${config.xdg.stateHome}/ravnix/antigravity-plugins.json";
  agy = lib.getExe cfg.package;

  store = self.packages.${pkgs.stdenv.hostPlatform.system}.galdr-marketplace;
  enabledPlugins = lib.attrByPath [ "programs" "claude-code" "settings" "enabledPlugins" ] { } config;
  derivedPlugins = map (name: "${store}/plugins/${name}") (
    lib.filter (name: (enabledPlugins."${name}@galdr" or false) == true) store.plugins
  );

  # Off passes an empty list, so the step only removes what ravnix installed
  # and never forces the plugin list or the store on a disabled module.
  pluginList = json.generate "ravnix-antigravity-plugins.json" (
    if cfg.enable then map toString cfg.plugins else [ ]
  );

  sync = pkgs.writeShellScript "ravnix-antigravity-plugins" ''
    set -u
    export PATH=${
      lib.makeBinPath [
        pkgs.coreutils
        pkgs.diffutils
        pkgs.jq
      ]
    }''${PATH:+:$PATH}
    plugins_file=$1 plugins_dir=$2 plugin_data_dir=$3 state=$4 agy=$5

    note() {
      printf 'ravnix: antigravity plugins: %s\n' "$1" >&2
    }
    fail() {
      printf 'ravnix: cannot sync the Antigravity plugins: %s\n' "$1" >&2
      exit 1
    }
    safe_name() {
      local n=$1
      [[ -n $n ]] || return 1
      [[ $n != . && $n != .. && $n != */* ]] || return 1
      [[ ! $n =~ [[:cntrl:]] ]]
    }
    make_writable() {
      if [[ -d $1 && ! -L $1 ]]; then
        chmod -R u+w -- "$1" 2>/dev/null || true
      fi
    }
    make_plugin_writable() {
      make_writable "$plugins_dir/$1"
      make_writable "$plugin_data_dir/$1"
    }
    # read_plugin_name PATH: prints the name from PATH's manifest; on failure
    # prints nothing, leaves one line saying why on stderr, and returns 1.
    read_plugin_name() {
      local path=$1 manifest name
      for manifest in \
        "$path/.antigravity-plugin/plugin.json" \
        "$path/.gemini-plugin/plugin.json" \
        "$path/plugin.json" \
        "$path/.claude-plugin/plugin.json"; do
        if [[ -f $manifest ]]; then
          if name=$(jq -er '.name | select(type == "string" and length > 0)' "$manifest" 2>/dev/null); then
            printf '%s\n' "$name"
            return 0
          fi
          note "plugin $path: cannot read the plugin name from $manifest; skipped"
          return 1
        fi
      done
      note "plugin $path: no plugin manifest found; skipped"
      return 1
    }

    if [[ ! -x $agy ]]; then
      note "the Antigravity CLI at $agy is missing; plugins are left as they are"
      exit 0
    fi

    # prev: what ravnix installed last, as name -> path. A missing, unreadable
    # or malformed state file counts as empty; entries with unsafe names are
    # dropped.
    prev='{}'
    if [[ -r $state ]]; then
      raw='{}'
      if p=$(jq -sec 'if length == 1 and (.[0] | type) == "object" then .[0] else error("bad state") end' "$state" 2>/dev/null); then
        raw=$p
      fi
      while IFS= read -r -d "" name && IFS= read -r -d "" path; do
        if safe_name "$name"; then
          prev=$(jq -cS --arg n "$name" --arg p "$path" '.[$n] = $p' <<<"$prev")
        else
          note "ignoring the unsafe plugin name in $state"
        fi
      done < <(jq -j 'to_entries[] | select(.value | type == "string") | .key, "\u0000", .value, "\u0000"' <<<"$raw")
    fi
    result=$prev

    declare -A wanted=()
    while IFS= read -r -d "" path; do
      if [[ ! -d $path ]]; then
        note "plugin $path is not a directory; skipped"
        continue
      fi
      if ! name=$(read_plugin_name "$path"); then
        continue
      fi
      if ! safe_name "$name"; then
        note "plugin $path: invalid plugin name '$name'; skipped"
        continue
      fi
      if [[ -n ''${wanted["$name"]+x} ]]; then
        note "plugin name $name is listed more than once; $path skipped"
        continue
      fi
      wanted["$name"]=$path

      make_plugin_writable "$name"
      if "$agy" plugin install "$path" >/dev/null 2>&1; then
        result=$(jq -cS --arg n "$name" --arg p "$path" '.[$n] = $p' <<<"$result") ||
          fail "cannot record $name in $state"
      else
        rc=$?
        note "agy plugin install $name from $path failed (exit $rc)"
      fi
    done < <(jq -j '.[] | select(type == "string") | . + "\u0000"' "$plugins_file")

    # Names in the state that are no longer listed are ravnix's and go, after
    # the installed tree is made writable.
    while IFS= read -r -d "" name; do
      if [[ -n ''${wanted["$name"]+x} ]]; then
        continue
      fi
      make_plugin_writable "$name"
      if "$agy" plugin uninstall "$name" >/dev/null 2>&1; then
        result=$(jq -cS --arg n "$name" 'del(.[$n])' <<<"$result") ||
          fail "cannot drop $name from $state"
      else
        rc=$?
        note "agy plugin uninstall $name failed (exit $rc)"
      fi
    done < <(jq -j 'keys[] | . + "\u0000"' <<<"$prev")

    if [[ $result == '{}' ]]; then
      rm -f -- "$state" || fail "cannot remove $state"
      exit 0
    fi
    if [[ -f $state ]] && [[ $(cat -- "$state" 2>/dev/null) == "$result" ]]; then
      chmod 600 -- "$state" || fail "cannot set the mode of $state"
      exit 0
    fi
    dir=''${state%/*}
    mkdir -p -- "$dir" || fail "cannot make $dir"
    tmp=$(mktemp "$state.XXXXXX") || fail "cannot write $state"
    if ! { printf '%s\n' "$result" >"$tmp" && chmod 600 -- "$tmp" && mv -fT -- "$tmp" "$state"; }; then
      rm -f -- "$tmp"
      fail "cannot write $state"
    fi
  '';
in
{
  config = lib.mkMerge [
    (lib.mkIf cfg.enable {
      ravnix.antigravity.plugins = lib.mkDefault derivedPlugins;
    })

    {
      home.activation.ravnixAntigravityPlugins = lib.hm.dag.entryAfter [
        "writeBoundary"
        "ravnixAntigravityDir"
      ] ''
        if [[ -v DRY_RUN ]]; then
          echo ${lib.escapeShellArg (
            if cfg.enable then
              "Would install ravnix's Antigravity plugins into ${pluginsDir}"
            else
              "Would remove ravnix's Antigravity plugins from ${pluginsDir}"
          )}
        else
          ${sync} ${lib.escapeShellArg pluginList} ${lib.escapeShellArg pluginsDir} ${lib.escapeShellArg pluginDataDir} ${lib.escapeShellArg stateFile} ${lib.escapeShellArg agy}
        fi
      '';
    }
  ];
}
