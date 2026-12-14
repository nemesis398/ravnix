# Claude Code's Remote Control on the server, as the development VM it
# replaces had it, once per folder of ravnix.server.remoteControlFolders: an
# environment that claude.ai and the phone app list by name, and from which a
# session started on the phone gets a git worktree of the folder (or works in
# the folder itself, for the vault). It makes only outbound connections;
# nothing listens, so no port is opened and the mesh is not involved.
#
# One unit per folder. The first folder's is claude-remote-control, named by
# the host (`--name muninn`), as the one folder of the former remoteControlDir
# was, so a switch from that option keeps its unit and its name on claude.ai;
# each other one is claude-remote-control-<last name of the folder>, named
# <host>-<last name>, so claude.ai tells the folders apart. Hence the last
# names must differ, may not be `roll` (claude-update.nix has
# claude-remote-control-roll), and must be fit for a unit name.
#
# A folder waits without a session (`--no-create-session-in-dir`). Claude Code
# otherwise starts one in advance: with its MCP servers it held 140 of a
# unit's 160 MB, and every folder stood as an empty entry in the phone's
# list. A session now begins when the phone or a claude.ai project asks for
# one, and archiving it there ends its process and removes its worktree; a
# worktree with uncommitted changes is kept (both seen on 2026-12-13 with
# Claude Code 2.1.346). The price: what a stop of the unit leaves is archived,
# where Claude Code would otherwise offer it again after the start.
#
# The vault (ravnix.link.vault) is worked in, never in a worktree of it: its
# folder must have worktree = false, and the module refuses it on. That
# compares the paths as written; a folder that reaches the vault through a
# symlink (~/Documents is one to ~/Nextcloud/Documents on muninn) is caught at
# the start, where the condition helper resolves both and skips a worktree
# unit whose folder is the vault.
#
# No rbw for a unit: the user manager points SSH_AUTH_SOCK at rbw's SSH agent
# and sets RBW_AGENT (modules/common/rbw.nix), and each unit unsets both. That
# alone is not enough, because rbw is on the PATH and finds its agent at
# $XDG_RUNTIME_DIR/rbw/socket by itself, so the unit's processes cannot reach
# that directory at all (InaccessiblePaths=, a mount namespace of the user
# manager's own, which needs user namespaces). The directory is made before
# the start if rbw's agent has not made it yet, because a path that is not
# there is not hidden, and one made later would be reachable. A session from
# the phone thus neither signs nor logs in with the vault's keys and cannot
# start rbw's agent; its git pushes take a repository's own deploy key.
#
# Deploy keys: a folder with `push` (the forge, the port, the repository)
# gets an ed25519 key of its own, made on the host by the oneshot user unit
# ravnix-deploy-keys when it is missing, as
# ~/.local/state/ravnix-deploy-keys/<last name>/id_ed25519 (directories 0700,
# key 0600), never in git, the store or Bitwarden. The same unit writes every
# public key, each after its ssh:// URL, to
# ~/.local/state/ravnix-deploy-keys/.deploy-keys.pub, which is what to
# register as a write deploy key on each forge; main stays protected there.
# The list lies inside the key root, under a name no folder can take (a
# folder's name never begins with a dot, by the assertion below), so the
# units' seal hides it too. The keys have a
# directory of their own, not one under ~/.local/state/ravnix, because the
# units' seal below covers the whole directory, and ~/.local/state/ravnix
# holds what Claude Code needs in a unit too, such as the galdr marketplace
# link (ravnix.claude.galdr.marketplace). A key of a folder
# that leaves the list stays on disk until removed by hand.
#
# Each unit's git takes its own wrapper as GIT_SSH_COMMAND (GIT_SSH_VARIANT=ssh,
# so git passes -p and the host as it would to ssh). The wrapper reads the
# repository from the command git asks ssh to run (git-receive-pack
# '<path>'), and only when the user@host, the port and the path (a leading /
# and a trailing .git aside) are the folder's own does it run ssh, with -F
# none (no ~/.ssh/config, so no sk-agent and no other identity), that one key,
# IdentitiesOnly, no agent and StrictHostKeyChecking=yes against the user's
# and the system's known_hosts; for anything else it refuses and offers no
# key. That depends on neither rbw nor SSH_AUTH_SOCK. A unit without `push`
# gets a wrapper that refuses every ssh remote. Each unit sees
# ~/.local/state/ravnix-deploy-keys as an empty read-only tmpfs
# (TemporaryFileSystem=) with its own key directory alone bound into it
# read-only (BindReadOnlyPaths=), so it sees no other folder's key and no key
# made after its start, and cannot plant a directory or a symlink there. The
# list is hidden by the same seal, also once the keygen has written it anew:
# a read-only bind of the list itself would follow the old file, which the
# keygen's move replaces, and leave the new one writable in a running unit.
# The keygen writes the new list beside the old one and moves it over that,
# and stops if a directory is in its place. It stops at a symlink or a
# directory it does not own on the way to a key, at a key that is a symlink
# or not the user's, and at a key that yields no public key, and then leaves
# .deploy-keys.pub as it was, so no URL is listed without its key.
#
# Threat model: mistakes, not malice. The units and the user's own processes
# share one uid. The wrapper and the hidden paths keep a session from pushing
# with the wrong key by mistake; a process that sets out to escape them
# (`systemd-run --user`, /proc/<pid>/root, a planted ~/.bashrc) can read every
# deploy key, as it can reach rbw past the hiding above. That is accepted,
# because such a process can push branches but never main: main is protected
# on every forge, and changes reach it through reviewed pull requests alone.
# One uid per unit would be
# a step of its own. Another account cannot read the keys.
#
# Commits in a unit are unsigned: the unit has no SSH agent to sign with
# (above), so its environment sets commit.gpgsign=false and
# tag.gpgsign=false (signByDefault signs annotated tags too) through
# GIT_CONFIG_COUNT/GIT_CONFIG_KEY_<n>/GIT_CONFIG_VALUE_<n>; its work reaches main
# only through a pull request the user reviews.
#
# Each unit is a user unit of the account (the manager runs without a login,
# modules/workbench/default.nix). It runs `claude` through the user's profile,
# so it is the Claude Code of the host, with the wrapper that sets
# DISABLE_AUTOUPDATER=1: Nix does the updating. The unit's text does not change
# with a new Claude Code, so a switch to a system that differs only in Claude
# Code does not end the phone's sessions (a change of the helper below, or of
# the programs it uses, does restart the unit). A running Remote Control stays
# on the version it started with until it is restarted
# (`systemctl --user restart claude-remote-control`), because the claude-roll
# tool (Task 6.2) restarts the sessions in herdr's panes and this one is not
# in a pane; after an update, claude-remote-control-roll.service
# (./claude-update.nix) restarts each unit once it holds no phone session.
#
# What that VM learned, and what is done about it:
#   - The first run asks "Enable Remote Control? (y/n)" on a terminal, which a
#     unit does not have, so the unit used to crash and restart every half
#     minute while `systemctl --user is-active` said "active". The answer is a
#     flag in ~/.claude.json (remoteDialogSeen), which ExecStartPre sets before
#     each start, in the file as it is. A ~/.claude.json that is not JSON stops
#     the start and is left alone.
#   - Claude Code must have had its first run on this machine. ~/.claude.json
#     is where it keeps the answers to every first-run dialog, and it lives in
#     $HOME beside ~/.claude/, so copying ~/.claude/ to a new machine leaves it
#     behind; without the answers Claude Code asks on a terminal that is not
#     there, which is the same loop. That the file exists proves nothing,
#     because other parts of ravnix make it too (the MCP servers of
#     ravnix.claude.mcpServers are merged into it, before any login). So an
#     ExecCondition= helper reads the key `hasCompletedOnboarding` and starts
#     the unit only when it is true. Evidence for that key, from the
#     packaged Claude Code 2.1.319 (`rg -a -o` over bin/.claude-unwrapped,
#     nothing run): `claude auth login` writes hasCompletedOnboarding: true
#     in its success path, right before it prints "Login successful."; the
#     interactive onboarding writes it when its last screen is confirmed; and
#     Claude Code's own repair of a damaged config treats it, with
#     oauthAccount, as the sign of a config that held a login. No ravnix
#     step writes it. oauthAccount was not taken, because the onboarding
#     screens are what block, and they key on hasCompletedOnboarding. A skip by
#     ExecCondition= (exit 1 to 254) leaves the unit inactive and not failed,
#     and Restart=always does not start it again, so nothing loops; the
#     helper says why on stderr, which is the journal.
#   - It must start in a project directory, never in $HOME: the trust dialog
#     does not save trust for $HOME. And Claude Code must trust that directory:
#     `claude remote-control` checks it before it starts and exits with
#     "Workspace not trusted: <dir>. Run `claude` in that directory first to
#     accept the trust dialog" (and with CI set it refuses at once, with no
#     dialog), which Restart=always would repeat every half minute. The same
#     helper therefore requires projects[<dir>].hasTrustDialogAccepted to be
#     true in ~/.claude.json. How 2.1.319 resolves it (read from the binary,
#     nothing run): the project key is the git root of the working directory,
#     as an absolute path with no trailing slash; trust is looked up for the
#     working directory and each folder above it, but only up to the git root,
#     and above the root only when there is no git root at all. The unit's
#     directory has a .git (a condition), so it is its own root, and the key is
#     the directory itself: trust on a parent folder is not honored, and the
#     helper does not honor it either. The directory is checked as configured
#     and as `realpath -m` resolves it, since Claude Code keys by the path the
#     process has, which is the resolved one.
#   - Which file Claude Code reads: ~/.claude/.config.json, when that legacy
#     file exists and is not empty, and $CLAUDE_CONFIG_DIR/.claude.json when
#     that variable is set, take the place of ~/.claude.json (2.1.319). The
#     unit sets neither and the helpers read ~/.claude.json only, so a
#     ~/.claude/ copied from a machine that has a legacy .config.json needs
#     the helpers to follow it (Task 4.5 copies ~/.claude/).
#   - It needs a claude.ai login; an API key or a setup token does not work.
#     `claude auth login` is interactive, so it is a step by hand (README.md),
#     and so is accepting the folder once (`cd` there and run `claude`). Until
#     the login, the first run, the trusted folder and the repository exist,
#     the unit does not
#     start and says so (a failed condition, or the helper's message), instead
#     of restarting every half minute behind an "active" that is not true.
#     Once they exist, `systemctl --user start claude-remote-control` starts
#     it, and it comes up by itself at every boot.
#   - ANTHROPIC_API_KEY and ANTHROPIC_BASE_URL are unset for it, so the login
#     is the one that counts.
#   - It runs with telemetry on, the one exception to ravnix's switch
#     (modules/common/claude-code.nix says why): with DISABLE_TELEMETRY or
#     DO_NOT_TRACK set, Claude Code evaluates no feature flags and declines
#     every session a claude.ai project starts on the host. The unit unsets
#     both, and CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC, which Claude Code
#     names beside them as turning the flags off (2.1.345). A settings'
#     env beats the unit's environment, and ravnix's declared settings set
#     none of the three; but a value the user puts into ~/.claude/settings.json
#     (or a downstream flake declares there), or the folder's
#     .claude/settings.json or settings.local.json env, still would, and
#     the unit would decline every thread with nothing in the journal. So
#     the unit's condition skips it when one of those files sets one, and
#     names the file and the variable. DISABLE_ERROR_REPORTING and
#     DISABLE_AUTOUPDATER stay set.
#
# Known gap (Task 4.3): a session started from the phone does not get the
# tokens of ravnix.shell.secretEnv. They reach `claude` through the shell
# function that reads them from rbw when you run it in a terminal, and a unit
# has no such shell.
{
  config,
  lib,
  pkgs,
  ...
}:
let
  os = config;
  user = os.ravnix.user.username;
  host = os.networking.hostName;
  folders = os.ravnix.server.remoteControlFolders;
  vault = os.ravnix.link.vault;
  # A path as Claude Code keys it: absolute, without a trailing slash.
  keyOf =
    p:
    let
      m = builtins.match "(.*[^/])/*" p;
    in
    if m == null then p else builtins.head m;
  entries = lib.imap0 (
    i: f:
    let
      dir = keyOf f.path;
      last = baseNameOf dir;
    in
    {
      inherit dir last;
      inherit (f) worktree push;
      isVault = vault != null && dir == keyOf vault;
      unit = if i == 0 then "claude-remote-control" else "claude-remote-control-${last}";
      name = if i == 0 then host else "${host}-${last}";
    }
  ) folders;
  lasts = map (e: e.last) entries;
  profile = "/etc/profiles/per-user/${user}/bin";
  ssh = os.programs.ssh.package;
  keyRoot = "${os.users.users.${user}.home}/.local/state/ravnix-deploy-keys";
  # Inside the key root, so the units' seal hides it; a folder's name never
  # begins with a dot (the first assertion), so no key directory takes it.
  keyList = "${keyRoot}/.deploy-keys.pub";
  keyDirOf = e: "${keyRoot}/${e.last}";
  pushed = lib.filter (e: e.push != null) entries;
  urlOf =
    p: "ssh://${p.user}@${p.host}${lib.optionalString (p.port != 22) ":${toString p.port}"}/${p.repo}";
in
{
  config = lib.mkIf (folders != [ ]) {
    assertions = lib.concatMap (e: [
      {
        assertion = builtins.match "[A-Za-z0-9_][A-Za-z0-9._-]*" e.last != null;
        # Also keeps a key directory off the list's name, .deploy-keys.pub.
        message = "ravnix.server.remoteControlFolders: ${e.dir} ends in a name that cannot name a unit and a Remote Control environment; use letters, digits, ., - and _, not first a . or -";
      }
      {
        assertion = lib.count (l: l == e.last) lasts == 1;
        message = "ravnix.server.remoteControlFolders: more than one folder has the same name ${e.last}, so their units and their names on claude.ai would be one";
      }
      {
        assertion = e.unit != "claude-remote-control-roll";
        message = "ravnix.server.remoteControlFolders: ${e.dir} would be the unit claude-remote-control-roll, which is the update's roll unit (claude-update.nix); put it first or rename it";
      }
      {
        assertion = !(e.isVault && e.worktree);
        message = "ravnix.server.remoteControlFolders: ${e.dir} is the vault (ravnix.link.vault), and its entry needs worktree = false: the vault is worked in, never in a worktree of it";
      }
    ]) entries;

    home-manager.users.${user} =
      { config, ... }:
      let
        userSettings = "${config.programs.claude-code.configDir}/settings.json";
        # What turns Claude Code's feature flags off (the header).
        flagSwitches = [
          "DISABLE_TELEMETRY"
          "DO_NOT_TRACK"
          "CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC"
        ];
        declaredSwitches = lib.filter (
          v: (config.programs.claude-code.settings.env or { }) ? ${v}
        ) flagSwitches;
        readyFor =
          e:
          pkgs.writeShellApplication {
            name = "ravnix-remote-control-ready";
            runtimeInputs = [
              pkgs.coreutils
              pkgs.jq
            ];
            text = ''
              file="$HOME/.claude.json"
              dir=${lib.escapeShellArg e.dir}
              # Every way out but success is exit 1, a skip that systemd takes
              # for a unit that does not need to run; 255 would be a failure
              # that Restart=always retries.
              if [ ! -f "$file" ]; then
                echo "$file does not exist, so Claude Code has not had its first run here; log in with claude auth login, then start this unit" >&2
                exit 1
              fi
              status=0
              jq -e '.hasCompletedOnboarding == true' "$file" >/dev/null 2>&1 || status=$?
              case "$status" in
                0) ;;
                1 | 4)
                  echo "$file does not say Claude Code finished its first run (hasCompletedOnboarding is not true), so Remote Control would ask its questions on no terminal; log in with claude auth login, then start this unit" >&2
                  exit 1
                  ;;
                *)
                  echo "$file is not JSON that holds an object (jq exit $status); Remote Control does not start, and the file is as it was" >&2
                  exit 1
                  ;;
              esac
              physical=$(realpath -m -- "$dir")
              ${lib.optionalString (e.worktree && vault != null) ''
                # The vault is never worked in a worktree, also when the
                # folder reaches it through a symlink (the header).
                if [ "$physical" = "$(realpath -m -- ${lib.escapeShellArg vault})" ]; then
                  echo "$dir is the vault (ravnix.link.vault) once its links are followed, and this unit would give each session a worktree of it; set worktree = false for it" >&2
                  exit 1
                fi
              ''}
              # A settings' env beats the unit's unset of the flag switches
              # (the header), and Claude Code would then decline every
              # thread a project starts, saying nothing here.
              for settings in ${lib.escapeShellArg userSettings} "$dir/.claude/settings.json" "$dir/.claude/settings.local.json"; do
                [ -f "$settings" ] || continue
                status=0
                found=$(jq -r --argjson names ${lib.escapeShellArg (builtins.toJSON flagSwitches)} \
                  '[.env? // {} | objects | keys[] | select(IN($names[]))] | join(", ")' \
                  "$settings" 2>/dev/null) || status=$?
                if [ "$status" != 0 ]; then
                  echo "$settings is not JSON (jq exit $status), so it cannot be told whether its env turns Claude Code's feature flags off; Remote Control does not start, and the file is as it was" >&2
                  exit 1
                fi
                if [ -n "$found" ]; then
                  echo "$settings sets $found in its env, which beats this unit's unset and turns Claude Code's feature flags off, so claude remote-control would decline every thread a claude.ai project starts here; take it out of that file's env, then start this unit" >&2
                  exit 1
                fi
              done
              # The folder: claude remote-control refuses one it does not trust.
              status=0
              jq -e --arg a "$dir" --arg b "$physical" \
                '.projects[$a].hasTrustDialogAccepted == true or .projects[$b].hasTrustDialogAccepted == true' \
                "$file" >/dev/null 2>&1 || status=$?
              case "$status" in
                0) exit 0 ;;
                1 | 4)
                  echo "$dir is not trusted by Claude Code (projects.\"$dir\".hasTrustDialogAccepted is not true in $file), and claude remote-control refuses a folder it does not trust; run claude once in $dir, accept the folder, then start this unit" >&2
                  ;;
                *)
                  echo "$file is not JSON that holds an object (jq exit $status); Remote Control does not start, and the file is as it was" >&2
                  ;;
              esac
              exit 1
            '';
          };

        prepare = pkgs.writeShellApplication {
          name = "ravnix-remote-control-prepare";
          runtimeInputs = [
            pkgs.coreutils
            pkgs.jq
          ];
          text = ''
            file="$HOME/.claude.json"
            # The unit's condition has checked the file; if it is gone since,
            # the start stops here and says so, because Claude Code would
            # ask its first-run questions on a terminal that is not there.
            [ -f "$file" ] || {
              echo "$file is gone; Remote Control does not start" >&2
              exit 1
            }
            seen=$(jq -r '.remoteDialogSeen // false' "$file") || {
              echo "$file is not JSON; Remote Control does not start, and the file is as it was" >&2
              exit 1
            }
            [ "$seen" != true ] || exit 0
            # The file is rewritten beside itself and moved over it, so the
            # whole file is either the old one or the new one.
            tmp=$(mktemp "$file.XXXXXX")
            trap 'rm -f -- "$tmp"' EXIT
            jq '.remoteDialogSeen = true' "$file" >"$tmp"
            chmod --reference="$file" "$tmp"
            mv -f -- "$tmp" "$file"
          '';
        };

        # One key per folder with `push`, made when missing (the header).
        keygen = pkgs.writeShellApplication {
          name = "ravnix-deploy-keys";
          runtimeInputs = [
            pkgs.coreutils
            ssh
          ];
          text = ''
            umask 077
            # A directory on the way to a key is the user's own, not a
            # symlink, or nothing is made.
            ownDir() {
              if [ -L "$1" ]; then
                echo "ravnix-deploy-keys: $1 is a symlink; no key is made and .deploy-keys.pub is as it was" >&2
                exit 1
              fi
              if [ -e "$1" ]; then
                if [ ! -d "$1" ] || [ ! -O "$1" ]; then
                  echo "ravnix-deploy-keys: $1 is not a directory of $(id -un); no key is made and .deploy-keys.pub is as it was" >&2
                  exit 1
                fi
              else
                mkdir "$1"
              fi
              chmod 0700 "$1"
            }
            mkdir -p ${lib.escapeShellArg (dirOf keyRoot)}
            ownDir ${lib.escapeShellArg keyRoot}
            list=${lib.escapeShellArg keyList}
            tmp=$(mktemp "$list.XXXXXX")
            trap 'rm -f -- "$tmp"' EXIT
            echo "# The deploy keys of ${host}'s Remote Control units: register each as a write deploy key on its repository." >"$tmp"
            ${lib.concatMapStrings (e: ''
              dir=${lib.escapeShellArg (keyDirOf e)}
              ownDir "$dir"
              if [ -L "$dir/id_ed25519" ] || { [ -e "$dir/id_ed25519" ] && [ ! -O "$dir/id_ed25519" ]; }; then
                echo "ravnix-deploy-keys: $dir/id_ed25519 is a symlink or not $(id -un)'s; .deploy-keys.pub is as it was" >&2
                exit 1
              fi
              if [ ! -e "$dir/id_ed25519" ]; then
                ssh-keygen -q -t ed25519 -N "" -C ${lib.escapeShellArg "${host}-${e.last} deploy key"} -f "$dir/id_ed25519" </dev/null
              fi
              chmod 0600 "$dir/id_ed25519"
              pub=$(ssh-keygen -y -f "$dir/id_ed25519" </dev/null) && [ -n "$pub" ] || {
                echo "ravnix-deploy-keys: ssh-keygen -y gives no public key for $dir/id_ed25519; .deploy-keys.pub is as it was" >&2
                exit 1
              }
              echo "${urlOf e.push} $pub" >>"$tmp"
            '') pushed}
            chmod 0644 "$tmp"
            # -T: a directory at the list's path stops the keygen, instead
            # of taking the list into it.
            mv -fT -- "$tmp" "$list"
          '';
        };

        # The unit's GIT_SSH_COMMAND: ssh with the folder's own key to its
        # own repository, and nothing else (the header).
        wrapperFor =
          e:
          pkgs.writeShellApplication {
            name = "ravnix-deploy-ssh-${e.last}";
            runtimeInputs = [ ssh ];
            text = ''
              refuse() {
                echo "ravnix-deploy-ssh (${e.unit}): $1; no key is offered" >&2
                exit 255
              }
              # git passes [-o option] [-p port] [-4|-6] [user@]host command.
              [ "$#" -ge 2 ] || refuse "called with $# arguments, not by git"
              args=("$@")
              target=''${args[$# - 2]}
              command=''${args[$# - 1]}
              port=22
              i=0
              while [ "$i" -lt $(($# - 2)) ]; do
                case ''${args[i]} in
                  -p) port=''${args[i + 1]}; i=$((i + 2)) ;;
                  -p*) port=''${args[i]#-p}; i=$((i + 1)) ;;
                  -o) i=$((i + 2)) ;;
                  *) i=$((i + 1)) ;;
                esac
              done
              re="^git-(upload-pack|receive-pack|upload-archive) '([^']*)'$"
              [[ $command =~ $re ]] || refuse "the command is not a git transfer: $command"
              path=''${BASH_REMATCH[2]}
              while [[ $path == /* ]]; do path=''${path#/}; done
              path=''${path%/}
              path=''${path%.git}
              ${
                if e.push == null then
                  ''
                    refuse "${e.dir} has no push remote, so this unit reaches no repository over ssh: $target:$port/$path"
                  ''
                else
                  ''
                    if [ "$target" != ${lib.escapeShellArg "${e.push.user}@${e.push.host}"} ] || [ "$port" != ${toString e.push.port} ] || [ "$path" != ${lib.escapeShellArg e.push.repo} ]; then
                      refuse "this unit reaches ${urlOf e.push} alone, not $target:$port/$path"
                    fi
                    key=${lib.escapeShellArg "${keyDirOf e}/id_ed25519"}
                    [ -r "$key" ] || refuse "$key is not there; ravnix-deploy-keys.service makes it"
                    exec ssh -F none -i "$key" -o IdentitiesOnly=yes -o IdentityAgent=none \
                      -o BatchMode=yes -o StrictHostKeyChecking=yes -o ControlMaster=no -o ControlPath=none \
                      "$@"
                  ''
              }
            '';
          };

        unitFor = e: {
          name = e.unit;
          value = {
            Unit = {
              Description = "Claude Code Remote Control session in ${e.dir}";
              # Not started until the login and the repository exist (see the
              # header); the condition fails quietly and `systemctl --user
              # status` says which one. The first run is checked by
              # ExecCondition= below.
              ConditionPathExists = [
                "%h/.claude/.credentials.json"
                "${e.dir}/.git"
              ];
            }
            // lib.optionalAttrs (pushed != [ ]) {
              # The keys are there before the unit starts, so its own is
              # bound into its sight (BindReadOnlyPaths= below).
              Wants = [ "ravnix-deploy-keys.service" ];
              After = [ "ravnix-deploy-keys.service" ];
            };
            Service = {
              Type = "simple";
              WorkingDirectory = e.dir;
              Environment = [
                "TERM=xterm-256color"
                "PATH=${profile}:/run/current-system/sw/bin"
                "GIT_SSH_COMMAND=${lib.getExe (wrapperFor e)}"
                "GIT_SSH_VARIANT=ssh"
                # Unsigned: no agent to sign with (the header).
                "GIT_CONFIG_COUNT=2"
                "GIT_CONFIG_KEY_0=commit.gpgsign"
                "GIT_CONFIG_VALUE_0=false"
                "GIT_CONFIG_KEY_1=tag.gpgsign"
                "GIT_CONFIG_VALUE_1=false"
              ];
              # rbw's agent and its SSH agent stay out of reach (header): out
              # of the environment, and the directory of their sockets out of
              # the unit's sight. `-`: ExecCondition= may run before the
              # directory exists; ExecStartPre= makes it, and each command
              # gets its own namespace, so the ones after see it hidden.
              InaccessiblePaths = [ "-%t/rbw" ];
              # The key root, the list in it, is empty and read-only, but for
              # the unit's own key directory, read-only too (the header).
              # `-`: a key that is not there yet is left out, and the wrapper
              # says so.
              TemporaryFileSystem = [ "${keyRoot}:ro" ];
              BindReadOnlyPaths = lib.optional (e.push != null) "-${keyDirOf e}";
              UnsetEnvironment = [
                "ANTHROPIC_API_KEY"
                "ANTHROPIC_BASE_URL"
                "SSH_AUTH_SOCK"
                "RBW_AGENT"
                # Feature flags on, or no thread of a project (the header).
                "DISABLE_TELEMETRY"
                "DO_NOT_TRACK"
                "CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC"
              ];
              ExecCondition = lib.getExe (readyFor e);
              ExecStartPre = [
                (lib.getExe prepare)
                "${pkgs.coreutils}/bin/mkdir -p -m 0700 %t/rbw"
              ];
              ExecStart =
                "${profile}/claude remote-control --name ${e.name} --no-create-session-in-dir"
                + lib.optionalString e.worktree " --spawn worktree";
              Restart = "always";
              RestartSec = 30;
            };
            Install.WantedBy = [ "default.target" ];
          };
        };
      in
      {
        # A downstream flake's declared switch: the condition would skip
        # every unit, so say so at the switch already.
        warnings =
          lib.optional (declaredSwitches != [ ])
            "programs.claude-code.settings.env sets ${lib.concatStringsSep ", " declaredSwitches}, which beats the Remote Control units' unset and turns Claude Code's feature flags off, so the units will not start (modules/workbench/remote-control.nix)";
        systemd.user.services =
          lib.listToAttrs (map unitFor entries)
          // lib.optionalAttrs (pushed != [ ]) {
            ravnix-deploy-keys = {
              Unit.Description = "Deploy keys of the Remote Control units, made where missing";
              Service = {
                Type = "oneshot";
                RemainAfterExit = true;
                ExecStart = lib.getExe keygen;
              };
              Install.WantedBy = [ "default.target" ];
            };
          };
      };
  };
}
