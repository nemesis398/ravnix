# The MCP servers of Antigravity (ravnix.antigravity.mcpServers and
# ravnix.antigravity.projectMcpServers): the defaults translate Claude Code's
# servers (ravnix.claude.mcpServers and ravnix.claude.projectMcpServers) with
# lib/antigravity-mcp.nix, an activation step merges the global set into
# ~/.gemini/config/mcp_config.json and each project's set into
# <dir>/.agents/mcp_config.json with claude/settings/sync-mcp.sh, and the
# project's .git/info/exclude gets one local line for its file. A project
# directory that does not exist or is not a git checkout (no .git directory)
# is skipped with one line on stderr and left out of the manifest, so ravnix
# never creates a project directory where a later git clone would fail.
#
# Why the bridge's store path: lib/antigravity-mcp.nix translates an HTTP
# server whose Authorization is "Bearer ${NAME}" into a stdio server running
# ravnix-mcp-bridge. Antigravity starts an MCP server without the user's
# profile on its PATH, so the module writes the bridge's store path instead
# of the bare command; the bridge in turn runs mcp-proxy and rbw by their
# own store paths (packages/ravnix-mcp-bridge). The bridge reads the token
# from the environment or through rbw and hands it to mcp-proxy only as
# API_ACCESS_TOKEN; neither a token nor a ${NAME} reference stays in the JSON.
#
# Why the project names carry the project- prefix: Antigravity loads the
# global and the workspace servers together and refuses duplicate names, so
# a server from ravnix.claude.projectMcpServers gets "project-" before its
# name; the global set keeps its names.
#
# Why the state lives beside the Claude state: sync-mcp.sh records the names
# it put into a file in a state file of its own, so a server ravnix wrote and
# no longer declares is taken out while every other server and key stays.
# The global config uses <stateHome>/ravnix/antigravity-mcp.json; each
# project config gets its own state file under antigravity-mcp-projects/,
# named by the directory's SHA-256, and antigravity-mcp-projects.json lists
# the directories ravnix has written so that a directory dropped from the
# declaration, or every one of them when the module is off, is cleaned too.
#
# Off: the activation step stays in place with empty sets, so turning
# ravnix.antigravity off removes what ravnix wrote and creates nothing when
# there is nothing to remove.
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
  # Built with the rbw whose agent runs, when home-manager runs one: an rbw
  # client of another version stops the agent it meets.
  bridge = lib.getExe (
    if config.programs.rbw.enable then
      ravnix.ravnix-mcp-bridge.override { rbwPackage = config.programs.rbw.package; }
    else
      ravnix.ravnix-mcp-bridge
  );
  inherit (import ../../../lib/antigravity-mcp.nix { inherit lib; }) toAntigravity;

  # toAntigravity writes the bare command for a bridged server; the module
  # points it at the package's executable.
  withBridge =
    server:
    if (server ? command) && server.command == "ravnix-mcp-bridge" then
      server // { command = bridge; }
    else
      server;

  translate = name: server: withBridge (toAntigravity name server);

  projectPrefix = "project-";
  translateProject =
    servers:
    lib.mapAttrs' (
      name: server:
      lib.nameValuePair "${projectPrefix}${name}" (translate name server)
    ) servers;

  claudeServers = config.ravnix.claude.mcpServers or { };
  claudeProjects = config.ravnix.claude.projectMcpServers or { };
  defaultServers = lib.mapAttrs translate claudeServers;
  defaultProjects = lib.mapAttrs (_: translateProject) claudeProjects;

  # A project directory is an absolute path with no slash at its end and no
  # . or .. part, the same rule ravnix.claude.projectMcpServers holds.
  isProjectDir =
    d:
    builtins.match "(/[^/]+)+" d != null
    && !(lib.any (part: part == "." || part == "..") (lib.splitString "/" d));

  home = config.home.homeDirectory;
  geminiDir = "${home}/.gemini";
  mcpConfig = "${geminiDir}/config/mcp_config.json";
  stateFile = "${config.xdg.stateHome}/ravnix/antigravity-mcp.json";

  # A server of the user's own with the bare ravnix-mcp-bridge command gets
  # the store path as well, so a private flake never builds the bridge itself.
  servers = json.generate "ravnix-antigravity-mcp-servers.json" (
    lib.optionalAttrs cfg.enable (lib.mapAttrs (_: withBridge) config.ravnix.antigravity.mcpServers)
  );
  projects = json.generate "ravnix-antigravity-mcp-projects.json" (
    lib.optionalAttrs cfg.enable (
      lib.mapAttrs (_: lib.mapAttrs (_: withBridge)) config.ravnix.antigravity.projectMcpServers
    )
  );

  # The activation steps and cas.sh, which sync-mcp.sh sources from beside it.
  steps = import ../../../claude/settings { inherit lib; };
  sync = pkgs.writeShellApplication {
    name = "ravnix-antigravity-mcp-sync";
    bashOptions = [ ];
    runtimeInputs = [
      pkgs.bash
      pkgs.coreutils
      pkgs.diffutils
      pkgs.gnugrep
      pkgs.jq
    ];
    text = ''
      set -u

      config=$1 state=$2 servers=$3 store=$4 projects=$5
      sync=${lib.escapeShellArg "${steps}/sync-mcp.sh"}
      bash='${lib.getExe pkgs.bash}'

      fail() {
        printf 'ravnix: cannot sync the Antigravity MCP servers: %s\n' "$1" >&2
        exit 1
      }

      project_states="''${state%.json}-projects"
      manifest="''${state%.json}-projects.json"

      if [[ -s $manifest ]]; then
        if jq -es 'length == 1 and (.[0] | type == "array" and all(.[]; type == "string"))' "$manifest" >/dev/null 2>&1; then
          prior=$(jq -cs '.[0]' "$manifest") || fail "cannot read $manifest"
        else
          fail "$manifest is not one JSON list of project directories; delete it to start over"
        fi
      else
        prior='[]'
      fi
      dirs=$(jq -cn --argjson prior "$prior" --slurpfile p "$projects" '$prior + ($p[0] | keys) | unique') ||
        fail "cannot read the project servers $projects"

      "$bash" "$sync" "$config" "$state" "$servers" "$store" || exit $?

      add_exclude() {
        local dir=$1 gitdir exclude
        gitdir=$dir/.git
        [[ -d $gitdir ]] || return 0
        mkdir -p -- "$gitdir/info" || fail "cannot make $gitdir/info"
        exclude=$gitdir/info/exclude
        if [[ -f $exclude ]] && grep -Fxq -- '.agents/mcp_config.json' "$exclude"; then
          return 0
        fi
        if [[ -s $exclude ]] && [[ -n $(tail -c 1 -- "$exclude") ]]; then
          printf '\n' >>"$exclude" || fail "cannot write $exclude"
        fi
        printf '%s\n' '.agents/mcp_config.json' >>"$exclude" || fail "cannot write $exclude"
      }

      kept='[]'
      if [[ $dirs != '[]' ]]; then
        mkdir -p -- "$project_states" || fail "cannot make $project_states"
        tmp=$(mktemp "$project_states/servers.XXXXXX") || fail "cannot write in $project_states"
        trap 'rm -f -- "$tmp"' EXIT
        while IFS= read -r -d "" dir; do
          if [[ ! -d $dir ]]; then
            printf 'ravnix: skipping Antigravity MCP project %s: the directory does not exist\n' "$dir" >&2
            continue
          fi
          if [[ ! -d $dir/.git ]]; then
            printf 'ravnix: skipping Antigravity MCP project %s: it has no .git directory\n' "$dir" >&2
            continue
          fi
          pstate="$project_states/$(printf '%s' "$dir" | sha256sum | cut -d' ' -f1).json"
          if jq -e --arg d "$dir" 'has($d)' "$projects" >/dev/null; then
            servers_for=$(jq -c --arg d "$dir" '.[$d]' "$projects") || fail "cannot read the servers of $dir"
          else
            servers_for='{}'
          fi
          printf '%s\n' "$servers_for" >"$tmp" || fail "cannot write $tmp"
          "$bash" "$sync" "$dir/.agents/mcp_config.json" "$pstate" "$tmp" "$store" || exit $?
          if [[ $servers_for == '{}' ]]; then
            rm -f -- "$pstate" || fail "cannot remove $pstate"
          else
            add_exclude "$dir"
            kept=$(jq -c --arg d "$dir" '. + [$d]' <<<"$kept") || fail "cannot record $dir"
          fi
        done < <(jq -j '.[] | . + "\u0000"' <<<"$dirs")
        rm -f -- "$tmp" || fail "cannot remove $tmp"
        trap - EXIT
      fi
      if [[ $kept == '[]' ]]; then
        rm -f -- "$manifest" || fail "cannot remove $manifest"
      else
        mtmp=$(mktemp "$manifest.XXXXXX") || fail "cannot write beside $manifest"
        if ! { printf '%s\n' "$kept" >"$mtmp" && mv -fT -- "$mtmp" "$manifest"; }; then
          rm -f -- "$mtmp"
          fail "cannot write $manifest"
        fi
      fi
      if [[ -d $project_states ]]; then
        rmdir -- "$project_states" 2>/dev/null || true
      fi
    '';
  };
in
{
  config = {
    ravnix.antigravity.mcpServers = lib.mkDefault defaultServers;
    ravnix.antigravity.projectMcpServers = lib.mkDefault defaultProjects;
    assertions = map (d: {
      assertion = isProjectDir d;
      message = "ravnix.antigravity.projectMcpServers.\"${d}\" is not a project directory: it must be an absolute path with no slash at its end and no . or .. part.";
    }) (lib.attrNames config.ravnix.antigravity.projectMcpServers);

    home.activation.ravnixAntigravityMcp = lib.hm.dag.entryAfter [ "writeBoundary" "ravnixAntigravityDir" ] ''
      if [[ -v DRY_RUN ]]; then
        echo ${lib.escapeShellArg (
          if cfg.enable then
            "Would put ravnix's MCP servers into ${mcpConfig}"
          else
            "Would take ravnix's MCP servers out of ${mcpConfig}"
        )}
      else
        ${sync}/bin/ravnix-antigravity-mcp-sync ${lib.escapeShellArg mcpConfig} ${lib.escapeShellArg stateFile} ${servers} ${builtins.storeDir} ${projects}
      fi
    '';
  };
}
