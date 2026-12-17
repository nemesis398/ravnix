# Antigravity plugins from the store (ravnix.antigravity.plugins and
# ravnix.antigravity.extraPlugins): each listed plugin directory is installed
# with `agy plugin install <path>`, over whatever is there. Setting
# ravnix.antigravity.plugins replaces the default list (the galdr plugins
# enabled for Claude); ravnix.antigravity.extraPlugins is installed beside it.
# A plugin ravnix installed that is no longer listed is removed with
# `agy plugin uninstall <name>`. The state file
# $XDG_STATE_HOME/ravnix/antigravity-plugins.json (mode 0600) maps each name
# ravnix installed to its store path and decides only removals: a plugin in
# neither the list nor the state is the user's and stays, and a name in the
# list belongs to ravnix even when the user installed it from GitHub before.
#
# A switch installs only what changed: when the state maps a listed name to
# the same store path and the plugin is still installed under
# ~/.gemini/config/plugins/<name>, agy is not called, so running agy panes
# keep the trees they loaded. An uninstall of a recorded name whose installed
# directory is gone drops the entry without calling agy.
#
# Why the installed tree is made writable first: agy copies a plugin from the
# read-only store, so the installed copy under ~/.gemini/config/plugins/<name>
# can hold read-only files and directories. A reinstall or an uninstall then
# fails on them, so the activation runs chmod -R u+w on that tree (and on
# ~/.gemini/config/plugin_data/<name>, when it exists) before calling agy.
#
# Every agy call runs under `timeout 30` with stdin from /dev/null and
# AGY_CLI_DISABLE_AUTO_UPDATE=1 exported in the step, so a hung or
# self-updating agy cannot stall a switch. A failing, timed-out or missing agy
# never fails the activation: the step leaves one line on stderr, which is
# the journal, with the last stderr line agy printed when there is one. The
# step records only the installs that succeeded. A failed install of a new
# plugin leaves it out of the state; a failed install or uninstall of a name
# already in the state keeps its old entry so the next switch retries it.
#
# A state file that cannot be read, or is not one JSON object mapping names
# to store paths (concatenated objects included), leaves one line on stderr
# and is moved aside to <state>.bad, never silently replaced.
#
# The plugin name comes from the plugin's own manifest, in the order agy
# looks: .antigravity-plugin/plugin.json, .gemini-plugin/plugin.json,
# plugin.json, then .claude-plugin/plugin.json (Claude Code's plugin shape,
# which agy installs as it is).
#
# Off: the step stays in place with an empty list, so turning Antigravity off
# uninstalls what ravnix installed and removes the state file. It does not
# evaluate cfg.package; it finds agy on PATH at run time and does nothing when
# there is none. A plugin ravnix never recorded is left alone, and with no
# state file nothing is created. DRY_RUN prints what it would do and writes
# nothing.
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
  # Off passes an empty argument: the unfree CLI package is never evaluated on
  # a host that does not allow it, and the step finds agy on PATH instead.
  # getExe' rather than getExe, so a stand-in package without meta.mainProgram
  # still evaluates; the step skips a bin/agy that is not there.
  agy = if cfg.enable then lib.getExe' cfg.package "agy" else "";

  store = self.packages.${pkgs.stdenv.hostPlatform.system}.galdr-marketplace;
  enabledPlugins = lib.attrByPath [ "programs" "claude-code" "settings" "enabledPlugins" ] { } config;
  derivedPlugins = map (name: "${store}/plugins/${name}") (
    lib.filter (name: (enabledPlugins."${name}@galdr" or false) == true) store.plugins
  );

  # Off passes an empty list, so the step only removes what ravnix installed
  # and never forces the plugin list or the store on a disabled module.
  pluginList = json.generate "ravnix-antigravity-plugins.json" (
    if cfg.enable then map toString (cfg.plugins ++ cfg.extraPlugins) else [ ]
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
    export AGY_CLI_DISABLE_AUTO_UPDATE=1
    plugins_file=$1 plugins_dir=$2 plugin_data_dir=$3 state=$4 agy=''${5:-}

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
    # run_agy ARGS...: runs agy under a timeout with stdin closed and captures
    # its stderr. Sets agy_rc to the exit status and agy_err to the last line
    # of stderr when the call failed.
    agy_rc=0
    agy_err=
    run_agy() {
      local err line
      err=$(timeout 30 "$agy" "$@" </dev/null 2>&1 >/dev/null)
      agy_rc=$?
      agy_err=
      if [[ -n $err ]]; then
        while IFS= read -r line; do
          agy_err=$line
        done <<<"$err"
      fi
    }
    agy_diag() {
      if [[ -n $agy_err ]]; then
        printf ': %s' "$agy_err"
      fi
    }

    # Off has no configured agy: find one on PATH, and do nothing without it.
    if [[ -z $agy ]]; then
      agy=$(type -P agy 2>/dev/null || true)
      if [[ -z $agy ]]; then
        exit 0
      fi
    fi
    if [[ ! -x $agy ]]; then
      note "the Antigravity CLI at $agy is missing; plugins are left as they are"
      exit 0
    fi

    # prev: what ravnix installed last, as name -> path. A missing state file
    # is empty; an unreadable or malformed one leaves one line and is moved
    # aside to <state>.bad. Entries with unsafe names are dropped.
    prev='{}'
    if [[ -e $state ]]; then
      raw=
      if [[ -r $state ]] &&
        raw=$(jq -sec 'if length == 1 and (.[0] | type) == "object" and all(.[0][]; type == "string") then .[0] else error("bad state") end' "$state" 2>/dev/null); then
        :
      else
        note "state file $state is unreadable or not one JSON object; moved aside to $state.bad"
        mv -f -- "$state" "$state.bad" || fail "cannot move $state aside"
        raw='{}'
      fi
      while IFS= read -r -d "" name && IFS= read -r -d "" path; do
        if safe_name "$name"; then
          prev=$(jq -cS --arg n "$name" --arg p "$path" '.[$n] = $p' <<<"$prev") ||
            fail "cannot read $state"
        else
          note "ignoring the unsafe plugin name in $state"
        fi
      done < <(jq -j 'to_entries[] | .key, "\u0000", .value, "\u0000"' <<<"$raw")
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

      # Unchanged since the last switch: leave the installed tree in place.
      if [[ -e $plugins_dir/$name ]] &&
        [[ $(jq -r --arg n "$name" '.[$n] // empty' <<<"$prev") == "$path" ]]; then
        continue
      fi

      make_plugin_writable "$name"
      run_agy plugin install "$path"
      if [[ $agy_rc == 0 ]]; then
        result=$(jq -cS --arg n "$name" --arg p "$path" '.[$n] = $p' <<<"$result") ||
          fail "cannot record $name in $state"
      elif [[ $agy_rc == 124 ]]; then
        note "agy plugin install $name from $path timed out after 30s$(agy_diag)"
      else
        note "agy plugin install $name from $path failed (exit $agy_rc)$(agy_diag)"
      fi
    done < <(jq -j '.[] | select(type == "string") | . + "\u0000"' "$plugins_file")

    # Names in the state that are no longer listed are ravnix's and go. A
    # name whose installed directory is already gone is dropped without
    # calling agy; otherwise the tree is made writable first.
    while IFS= read -r -d "" name; do
      if [[ -n ''${wanted["$name"]+x} ]]; then
        continue
      fi
      if [[ ! -e $plugins_dir/$name ]]; then
        result=$(jq -cS --arg n "$name" 'del(.[$n])' <<<"$result") ||
          fail "cannot drop $name from $state"
        continue
      fi
      make_plugin_writable "$name"
      run_agy plugin uninstall "$name"
      if [[ $agy_rc == 0 ]]; then
        result=$(jq -cS --arg n "$name" 'del(.[$n])' <<<"$result") ||
          fail "cannot drop $name from $state"
      elif [[ $agy_rc == 124 ]]; then
        note "agy plugin uninstall $name timed out after 30s$(agy_diag)"
      else
        note "agy plugin uninstall $name failed (exit $agy_rc)$(agy_diag)"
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
