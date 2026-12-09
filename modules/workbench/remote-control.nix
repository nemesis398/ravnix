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
      inherit (f) worktree;
      isVault = vault != null && dir == keyOf vault;
      unit = if i == 0 then "claude-remote-control" else "claude-remote-control-${last}";
      name = if i == 0 then host else "${host}-${last}";
    }
  ) folders;
  lasts = map (e: e.last) entries;
  profile = "/etc/profiles/per-user/${user}/bin";
in
{
  config = lib.mkIf (folders != [ ]) {
    assertions = lib.concatMap (e: [
      {
        assertion = builtins.match "[A-Za-z0-9_][A-Za-z0-9._-]*" e.last != null;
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
      { ... }:
      let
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
            };
            Service = {
              Type = "simple";
              WorkingDirectory = e.dir;
              Environment = [
                "TERM=xterm-256color"
                "PATH=${profile}:/run/current-system/sw/bin"
              ];
              # rbw's agent and its SSH agent stay out of reach (header): out
              # of the environment, and the directory of their sockets out of
              # the unit's sight. `-`: ExecCondition= may run before the
              # directory exists; ExecStartPre= makes it, and each command
              # gets its own namespace, so the ones after see it hidden.
              InaccessiblePaths = "-%t/rbw";
              UnsetEnvironment = [
                "ANTHROPIC_API_KEY"
                "ANTHROPIC_BASE_URL"
                "SSH_AUTH_SOCK"
                "RBW_AGENT"
              ];
              ExecCondition = lib.getExe (readyFor e);
              ExecStartPre = [
                (lib.getExe prepare)
                "${pkgs.coreutils}/bin/mkdir -p -m 0700 %t/rbw"
              ];
              ExecStart =
                "${profile}/claude remote-control --name ${e.name}"
                + lib.optionalString e.worktree " --spawn worktree";
              Restart = "always";
              RestartSec = 30;
            };
            Install.WantedBy = [ "default.target" ];
          };
        };
      in
      {
        systemd.user.services = lib.listToAttrs (map unitFor entries);
      };
  };
}
