# Google's Antigravity CLI (agy), as a home-manager module: the command on
# PATH, the auto-updater off, ~/.gemini private, and the CLI's settings file
# writable through cas.sh. The options are in modules/options/antigravity.nix;
# the flake's homeModules.antigravity is the way in. This file imports its
# siblings permissions.nix, mcp.nix, rules.nix, hooks.nix and plugins.nix,
# which own the permissions, the MCP servers, the rules and skills, the
# user-level hooks file that installs the command guard, and the plugins
# installed from the store.
#
# Why the auto-updater is off: Nix installs agy, and a binary that replaced
# itself would be one ravnix's checks never saw. AGY_CLI_DISABLE_AUTO_UPDATE
# is set in the shell's session variables and the user manager's, as
# claude-code.nix sets Claude Code's switches, so an agy started from a pane
# or a unit gets it too.
#
# Why the settings are mutable and merged through cas.sh: Antigravity writes
# ~/.gemini/antigravity-cli/settings.json itself (settings, permissions,
# model), and a store link would make every such write fail. The activation
# step ravnixAntigravitySettings merges ravnix.antigravity.settings into the
# file: objects merge deeply and each other declared key replaces the file's
# value, whole arrays included, while undeclared keys stay. Antigravity's own
# "always allow" writes into permissions.{allow,ask,deny}, so those three
# lists merge by rule instead: the step records what ravnix declared last in
# $XDG_STATE_HOME/ravnix/antigravity-settings.json (mode 0600), and on a
# switch drops ravnix's old rules from the file's lists, adds ravnix's new
# ones without duplicates, and keeps the user's rules in their order. The
# default colorScheme = "terminal" takes the terminal's Catppuccin colors
# (ghostty is themed from the roles by the theme module), and
# toolPermission = "always-proceed" matches the automatic permission mode
# Claude Code runs in. The merge uses claude/settings/cas.sh, the same lock
# and compare-and-swap Claude Code's settings steps use.
#
# A missing or unreadable state file on a switch counts as "ravnix declared
# nothing before" (a first run). A malformed settings.json is still an error
# that leaves the file alone.
#
# Why ~/.gemini is 0700: Antigravity keeps its sign-in credentials under
# ~/.gemini (antigravity-cli/jetski_state.pbtxt, config/config.json), and
# the directory was 0755. The step ravnixAntigravityDir tightens it after the
# merge.
#
# Off by default: with ravnix.antigravity.enable = false nothing under
# ~/.gemini is written and no package or variable is added. The activation
# steps stay in place: the settings step then takes out what the state file
# says ravnix wrote, only where the file still holds ravnix's value (rules
# ravnix added are removed from the lists, the user's rules stay, and a key
# the user changed stays), deletes the state file, and does nothing when
# there is no settings file (it does not even make the directory).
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
  ravnixPackages = import ../../../lib/ravnix-packages.nix { inherit lib; } {
    packagesDir = ../../../packages;
    toolsDir = ../../../tools;
  };
  ravnix = pkgs.ravnix or (pkgs.extend ravnixPackages.overlay).ravnix;
  cliPackage =
    if cfg.pins == null then
      ravnix.antigravity-cli
    else
      ravnix.antigravity-cli.override { pin = (lib.importJSON cfg.pins).cli; };

  geminiDir = "${config.home.homeDirectory}/.gemini";
  settingsFile = "${geminiDir}/antigravity-cli/settings.json";
  stateFile = "${config.xdg.stateHome}/ravnix/antigravity-settings.json";
  effectiveSettings = {
    colorScheme = "terminal";
    toolPermission = "always-proceed";
  } // cfg.settings;
  settingsJson = json.generate "ravnix-antigravity-settings.json" effectiveSettings;

  # The activation steps and cas.sh, which they source from beside them.
  steps = import ../../../claude/settings { inherit lib; };
  # sync SETTINGS STATE STORE MODE DECLARED: MODE 1 merges DECLARED into
  # SETTINGS, keeping the user's permission rules alongside ravnix's, and
  # records DECLARED in STATE (mode 0600); MODE 0 takes out what STATE says
  # ravnix wrote while each key or rule still holds ravnix's value, and
  # deletes STATE. A missing or unreadable STATE means ravnix declared
  # nothing before; MODE 0 touches nothing when SETTINGS is missing.
  sync = pkgs.writeShellScript "ravnix-antigravity-settings" ''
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
      printf 'ravnix: cannot merge the Antigravity settings into %s: %s\n' "$file" "$1" >&2
      exit 1
    }
    write_state() {
      local want tmp dir
      want=$(jq -cS . "$declared") || fail "cannot read $declared"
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
    if [[ ! -e $cas_target && $mode != 1 ]]; then
      if [[ $mode = 0 ]]; then rm -f -- "$state"; fi
      exit 0
    fi

    # prev: what ravnix declared last, {} when the state file is missing,
    # unreadable or malformed.
    prev='{}'
    if [[ -r $state ]]; then
      if p=$(jq -sec 'if length == 1 and (.[0] | type) == "object" then .[0] else error("bad state") end' "$state" 2>/dev/null); then
        prev=$p
      fi
    fi

    if [[ $mode = 1 ]]; then
      # shellcheck disable=SC2016  # the $ are jq's
      filter='
      def list_of: if type == "array" then . else [] end;
      def merge_list($cur; $old; $new):
        ((($cur | list_of) | map(select(. as $x | (($old | list_of) | index($x)) | not)))
          + ($new | list_of))
        | reduce .[] as $x ([]; if index($x) then . else . + [$x] end);
      def field($o; $k): if ($o | type) == "object" then $o[$k] else null end;
      $ours[0] as $n
      | ($prev | if type == "object" then . else {} end) as $p
      | if ($n | type) != "object" then error("the declared settings are no JSON object")
        elif type != "object" then error("the settings are no JSON object")
        else
          . as $cur
          | ($cur * $n) as $base
          | (field($p; "permissions")) as $pp
          | (field($n; "permissions")) as $np
          | if ($np | type) == "object" then
              reduce ("allow", "ask", "deny") as $k ($base;
                if ($np | has($k)) then
                  .permissions = (
                    (if (.permissions | type) == "object" then .permissions else {} end)
                    | .[$k] = merge_list(field(field($cur; "permissions"); $k); field($pp; $k); $np[$k]))
                elif ($pp | type) == "object" and ($pp | has($k)) then
                  if (.permissions | type) == "object" and (.permissions | has($k)) then
                    .permissions[$k] = merge_list(field(field($cur; "permissions"); $k); field($pp; $k); [])
                  else . end
                else . end)
            elif ($n | has("permissions")) then $base
            elif ($pp | type) == "object" then
              reduce ("allow", "ask", "deny") as $k ($base;
                if ($pp | has($k)) and (.permissions | type) == "object" and (.permissions | has($k)) then
                  .permissions[$k] = merge_list(field(field($cur; "permissions"); $k); field($pp; $k); [])
                else . end)
            else $base end
        end'
      cas_apply "$file" "$filter" --argjson prev "$prev" --slurpfile ours "$declared"
      write_state
    else
      if [[ $prev == '{}' ]]; then
        rm -f -- "$state"
        exit 0
      fi
      # shellcheck disable=SC2016  # the $ are jq's
      filter='
      def clean($cur; $prev):
        if ($prev | type) == "object" then
          if ($cur | type) != "object" then {present: true, value: $cur}
          else
            (reduce ($prev | keys_unsorted[]) as $k ({value: $cur};
               .value as $v
               | if ($v | has($k)) then
                   clean($v[$k]; $prev[$k]) as $r
                   | if $r.present then .value[$k] = $r.value
                     else .value |= del(.[$k]) end
                 else . end))
            | if .value == {} then {present: false, value: null}
              else {present: true, value: .value} end
          end
        elif $cur == $prev then {present: false, value: null}
        else {present: true, value: $cur} end;
      def clean_permissions($cur; $prev):
        if ($cur | type) != "object" then {present: true, value: $cur}
        else
          (reduce ($prev | keys_unsorted[]) as $k ({value: $cur};
             .value as $v
             | if ($v | has($k)) then
                 if ($k == "allow" or $k == "ask" or $k == "deny")
                    and ($prev[$k] | type) == "array" and ($v[$k] | type) == "array" then
                   ($v[$k] | map(select(. as $x | ($prev[$k] | index($x)) | not))) as $left
                   | if ($left | length) == 0 then .value |= del(.[$k])
                     else .value[$k] = $left end
                 else
                   clean($v[$k]; $prev[$k]) as $r
                   | if $r.present then .value[$k] = $r.value
                     else .value |= del(.[$k]) end
                 end
               else . end))
          | if .value == {} then {present: false, value: null}
            else {present: true, value: .value} end
        end;
      $prev as $p
      | if type != "object" then error("the settings are no JSON object")
        elif ($p | type) != "object" then .
        else
          reduce ($p | keys_unsorted[]) as $k (.;
            . as $root
            | if ($root | has($k)) then
                if $k == "permissions" and ($p.permissions | type) == "object" then
                  clean_permissions($root.permissions; $p.permissions) as $r
                  | if $r.present then .permissions = $r.value else del(.permissions) end
                else
                  clean($root[$k]; $p[$k]) as $r
                  | if $r.present then .[$k] = $r.value else del(.[$k]) end
                end
              else . end)
        end'
      cas_apply "$file" "$filter" --argjson prev "$prev"
      rm -f -- "$state"
    fi
  '';
in
{
  imports = [
    ../../options/antigravity.nix
    ./permissions.nix
    ./mcp.nix
    ./rules.nix
    ./hooks.nix
    (import ./plugins.nix { inherit self; })
  ];

  options.ravnix.antigravity.package = lib.mkOption {
    type = lib.types.package;
    default = cliPackage;
    defaultText = lib.literalExpression ''
      pkgs.ravnix.antigravity-cli, or overridden with the cli pin of
      ravnix.antigravity.pins
    '';
    description = ''
      The Antigravity CLI package. Defaults to ravnix's packages/antigravity-cli,
      built with the cli pin of ravnix.antigravity.pins when that is set.
    '';
  };

  config = lib.mkMerge [
    (lib.mkIf cfg.enable {
      home.packages = [ cfg.package ];
      home.sessionVariables.AGY_CLI_DISABLE_AUTO_UPDATE = "true";
      systemd.user.sessionVariables.AGY_CLI_DISABLE_AUTO_UPDATE = "true";
    })

    {
      home.activation.ravnixAntigravitySettings = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
        if [[ -v DRY_RUN ]]; then
          echo ${lib.escapeShellArg (
            if cfg.enable then
              "Would merge ravnix's Antigravity settings into ${settingsFile}"
            else
              "Would take ravnix's Antigravity settings out of ${settingsFile}"
          )}
        else
          ${sync} ${lib.escapeShellArg settingsFile} ${lib.escapeShellArg stateFile} ${builtins.storeDir} ${if cfg.enable then "1" else "0"} ${lib.escapeShellArg settingsJson}
        fi
      '';

      home.activation.ravnixAntigravityDir = lib.hm.dag.entryAfter [
        "writeBoundary"
        "ravnixAntigravitySettings"
      ] (
        lib.optionalString cfg.enable ''
          if [[ -v DRY_RUN ]]; then
            echo ${lib.escapeShellArg "Would tighten ${geminiDir} to 0700"}
          else
            if [[ -d ${lib.escapeShellArg geminiDir} ]]; then
              chmod 0700 ${lib.escapeShellArg geminiDir}
            fi
          fi
        ''
        + lib.optionalString (!cfg.enable) ''
          # Off: nothing under ~/.gemini is written. The step stays so the
          # activation keeps its steps across a switch from on to off.
          :
        ''
      );
    }
  ];
}
