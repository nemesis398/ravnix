# The user-level Antigravity hooks file that installs the command guard:
# ~/.gemini/config/hooks.json holds ravnix's group "ravnix", a PreToolUse
# entry with matcher run_command that runs the vendored hook shim with
# ravnix-command-guard. Antigravity's permission rules miss bash -c, full
# paths and git global options; the guard reads the whole command line
# (tools/ravnix-command-guard/README.md). The shim translates Antigravity's
# input to Claude's and back.
#
# Why the shim is a store path: Antigravity runs a hook command through
# sh -c without the user's profile on PATH, so the file scripts/hooks/shim/
# agent-hook-shim and the guard binary are named by their store paths. The
# timeout is 70 s, above the shim's own 55 s timeout, so the shim's
# non-blocking answer arrives before Antigravity's.
#
# The merge follows the settings merge in default.nix: an activation step
# uses claude/settings/cas.sh, so a switch re-reads the file under the lock,
# leaves it byte for byte when the JSON does not change, creates a missing
# file with mode 600 (in ~/.gemini/config, made 700), and records what
# ravnix declared in $XDG_STATE_HOME/ravnix/antigravity-hooks.json (mode
# 0600). Every top-level group stays as the user left it; only the group
# "ravnix" is set on a switch and removed when the command guard or the
# Antigravity module is off. A file that is not a JSON object is left alone
# with one warning line on stderr, never overwritten.
#
# Off by default with ravnix.antigravity.enable: with the module off nothing
# under ~/.gemini is written, the cleanup still runs, and a missing hooks
# file creates nothing, not even the directory.
{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.ravnix.antigravity;
  guard = config.ravnix.antigravity.commandGuard;
  on = cfg.enable && guard.enable;
  json = pkgs.formats.json { };
  ravnixPackages = import ../../../lib/ravnix-packages.nix { inherit lib; } {
    packagesDir = ../../../packages;
    toolsDir = ../../../tools;
  };
  ravnix = pkgs.ravnix or (pkgs.extend ravnixPackages.overlay).ravnix;

  geminiDir = "${config.home.homeDirectory}/.gemini";
  hooksFile = "${geminiDir}/config/hooks.json";
  stateFile = "${config.xdg.stateHome}/ravnix/antigravity-hooks.json";

  shim = ../../../scripts/hooks/shim/agent-hook-shim;
  guardExe = lib.getExe ravnix.ravnix-command-guard;
  hookGroup = {
    PreToolUse = [
      {
        matcher = "run_command";
        hooks = [
          {
            type = "command";
            command = "${shim} PreToolUse ${guardExe}";
            timeout = 70;
          }
        ];
      }
    ];
  };
  groupJson = json.generate "ravnix-antigravity-hooks-group.json" hookGroup;

  steps = import ../../../claude/settings { inherit lib; };
  # sync FILE STATE STORE MODE DECLARED: MODE 1 sets the top-level group
  # "ravnix" of FILE to DECLARED and records it in STATE (mode 0600), keeping
  # every other group; MODE 0 removes the group "ravnix" and deletes STATE.
  # A file that cannot be read as one JSON object is left alone with one
  # warning line; MODE 0 with no FILE changes nothing and makes no directory.
  sync = pkgs.writeShellScript "ravnix-antigravity-hooks" ''
    set -u
    export PATH=${
      lib.makeBinPath [
        pkgs.coreutils
        pkgs.diffutils
        pkgs.jq
      ]
    }''${PATH:+:$PATH}
    file=$1 state=$2 store=$3 mode=$4 declared=$5
    fail() {
      printf 'ravnix: cannot merge the Antigravity hooks into %s: %s\n' "$file" "$1" >&2
      exit 1
    }
    write_state() {
      local want tmp dir
      want=$(jq -cS -n --slurpfile g "$declared" '{ravnix: $g[0]}') || fail "cannot read $declared"
      if [[ -f $state ]] && [[ $(cat -- "$state" 2>/dev/null) == "$want" ]]; then
        chmod 600 -- "$state" || fail "cannot set the mode of $state"
        return 0
      fi
      if [[ $state == */* ]]; then
        dir=''${state%/*}
        mkdir -p -- "$dir" || fail "cannot make $dir"
      fi
      tmp=$(mktemp "$state.XXXXXX") || fail "cannot write $state"
      if ! { printf '%s\n' "$want" >"$tmp" && chmod 600 -- "$tmp" && mv -fT -- "$tmp" "$state"; }; then
        rm -f -- "$tmp"
        fail "cannot write $state"
      fi
    }
    . ${steps}/cas.sh || fail "cannot load ${steps}/cas.sh"
    cas_resolve "$file" "$store" || exit 0

    if [[ -e $cas_target && -s $cas_target ]]; then
      if ! jq -se 'length == 1 and (.[0] | type) == "object"' "$cas_target" >/dev/null 2>&1; then
        printf 'ravnix: leaving %s alone: it is not a JSON object\n' "$file" >&2
        exit 0
      fi
    fi

    if [[ ! -e $cas_target && $mode != 1 ]]; then
      if [[ $mode = 0 ]]; then rm -f -- "$state"; fi
      exit 0
    fi

    if [[ $mode = 1 ]]; then
      if [[ ! -d ''${cas_target%/*} ]]; then
        mkdir -p -- "''${cas_target%/*}" || fail "cannot make ''${cas_target%/*}"
        chmod 700 -- "''${cas_target%/*}" || fail "cannot set the mode of ''${cas_target%/*}"
      fi
      # shellcheck disable=SC2016  # the $ are jq's
      filter='
      $ours[0] as $g
      | if type != "object" then error("the hooks are no JSON object") else . end
      | .ravnix = $g'
      cas_apply "$file" "$filter" --slurpfile ours "$declared"
      write_state
    else
      # shellcheck disable=SC2016  # the $ are jq's
      filter='
      if type != "object" then error("the hooks are no JSON object") else del(.ravnix) end'
      cas_apply "$file" "$filter"
      rm -f -- "$state" || fail "cannot remove $state"
    fi
  '';
in
{
  options.ravnix.antigravity.commandGuard = {
    enable = lib.mkOption {
      type = lib.types.bool;
      default = config.ravnix.antigravity.enable;
      defaultText = lib.literalExpression "ravnix.antigravity.enable";
      description = ''
        Install ravnix's PreToolUse command guard for Antigravity in
        `~/.gemini/config/hooks.json`: the group `ravnix` runs the hook shim
        with `ravnix-command-guard` on `run_command`. Defaults to
        `ravnix.antigravity.enable`. When false, only the group `ravnix` is
        removed and every other group stays as the user left it.
      '';
    };
  };

  config = {
    home.activation.ravnixAntigravityHooks = lib.hm.dag.entryAfter [
      "writeBoundary"
      "ravnixAntigravityDir"
    ] ''
      if [[ -v DRY_RUN ]]; then
        echo ${lib.escapeShellArg (
          if on then
            "Would merge ravnix's Antigravity hooks into ${hooksFile}"
          else
            "Would remove ravnix's Antigravity hooks from ${hooksFile}"
        )}
      else
        ${sync} ${lib.escapeShellArg hooksFile} ${lib.escapeShellArg stateFile} ${builtins.storeDir} ${if on then "1" else "0"} ${lib.escapeShellArg groupJson}
      fi
    '';
  };
}
