# The user-level Antigravity hooks file that installs the command guard:
# ~/.gemini/config/hooks.json holds ravnix's group "ravnix", two PreToolUse
# entries with matchers run_command and send_command_input that run the
# vendored hook shim with ravnix-command-guard. Antigravity's permission rules
# miss bash -c, full paths and git global options; the guard reads the whole
# command line (tools/ravnix-command-guard/README.md). The shim translates
# Antigravity's input to Claude's and back. send_command_input feeds text into
# a running shell; the shim passes it through and the guard allows non-Bash
# tools, while the matcher routes it through the same hook.
#
# Why the wrappers are store scripts: Antigravity runs a hook command through
# sh -c without the user's profile on PATH, so the command names two store
# wrappers from hook-wrappers.nix. The shim wrapper puts jq and coreutils from
# the store on PATH and execs the unchanged shim with the guard; the guard
# wrapper runs ravnix-command-guard and turns a non-zero exit or a signal into
# Claude's PreToolUse deny JSON with exit 0, so a crashed or missing guard is a
# deny. The timeout is 70 s, above the shim's own 55 s timeout, so the shim's
# non-blocking answer arrives before Antigravity's.
#
# The merge follows the settings merge in default.nix: an activation step
# uses claude/settings/cas.sh, so a switch re-reads the file under the lock,
# leaves it byte for byte when the JSON does not change, and creates a missing
# file with mode 600 (in ~/.gemini/config, made 700). Every top-level group
# stays as the user left it; the group "ravnix" belongs to ravnix, is set on a
# switch and removed when the command guard or the Antigravity module is off.
# A file that is not a JSON object, or a symlink into the Nix store, is left
# alone with one warning line on stderr naming the file, never overwritten.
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

  wrappers = import ./hook-wrappers.nix { inherit pkgs lib; };
  shimWrapper = wrappers.shim ../../../scripts/hooks/shim/agent-hook-shim;
  guardExe = lib.getExe ravnix.ravnix-command-guard;
  guardWrapper = wrappers.guard guardExe;
  hook = {
    type = "command";
    command = "${shimWrapper} PreToolUse ${guardWrapper}";
    timeout = 70;
  };
  hookGroup = {
    PreToolUse = [
      {
        matcher = "run_command";
        hooks = [ hook ];
      }
      {
        matcher = "send_command_input";
        hooks = [ hook ];
      }
    ];
  };
  groupJson = json.generate "ravnix-antigravity-hooks-group.json" hookGroup;

  steps = import ../../../claude/settings { inherit lib; };
  # sync FILE STORE MODE DECLARED: MODE 1 sets the top-level group "ravnix"
  # of FILE to DECLARED, keeping every other group; MODE 0 removes the group
  # "ravnix", which belongs to ravnix. A file that cannot be read as one JSON
  # object, or a symlink into STORE, is left alone with one warning line;
  # MODE 0 with no FILE changes nothing and makes no directory.
  sync = pkgs.writeShellScript "ravnix-antigravity-hooks" ''
    set -u
    export PATH=${
      lib.makeBinPath [
        pkgs.coreutils
        pkgs.diffutils
        pkgs.jq
      ]
    }''${PATH:+:$PATH}
    file=$1 store=$2 mode=$3 declared=$4
    fail() {
      printf 'ravnix: cannot merge the Antigravity hooks into %s: %s\n' "$file" "$1" >&2
      exit 1
    }
    . ${steps}/cas.sh || fail "cannot load ${steps}/cas.sh"
    if ! cas_resolve "$file" "$store"; then
      printf 'ravnix: leaving %s alone: it is a symlink into the Nix store (%s)\n' "$file" "$cas_target" >&2
      exit 0
    fi

    if [[ -e $cas_target && -s $cas_target ]]; then
      if ! jq -se 'length == 1 and (.[0] | type) == "object"' "$cas_target" >/dev/null 2>&1; then
        printf 'ravnix: leaving %s alone: it is not a JSON object\n' "$file" >&2
        exit 0
      fi
    fi

    if [[ ! -e $cas_target && $mode != 1 ]]; then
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
    else
      # shellcheck disable=SC2016  # the $ are jq's
      filter='
      if type != "object" then error("the hooks are no JSON object") else del(.ravnix) end'
      cas_apply "$file" "$filter"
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
        with `ravnix-command-guard` on `run_command` and
        `send_command_input`. Defaults to `ravnix.antigravity.enable`. When
        false, only the group `ravnix` is removed and every other group stays
        as the user left it.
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
        ${sync} ${lib.escapeShellArg hooksFile} ${builtins.storeDir} ${if on then "1" else "0"} ${lib.escapeShellArg groupJson}
      fi
    '';
  };
}
