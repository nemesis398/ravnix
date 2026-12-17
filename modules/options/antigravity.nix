# Google's Antigravity beside Claude Code: the CLI (agy) on both hosts and
# the desktop App on the laptop, off by default and turned on by the private
# flake. The CLI's settings file is merged through cas.sh
# (modules/common/antigravity); the permission rules and the MCP servers are
# translated into Antigravity's own config by the sibling modules of that
# directory.
{ lib, ... }:
let
  inherit (lib) mkOption types;

  # What JSON can hold. No Nix paths: a path would be copied into the store
  # and rendered as its store path.
  json =
    types.nullOr (
      types.oneOf [
        types.bool
        types.int
        types.float
        types.str
        (types.attrsOf json)
        (types.listOf json)
      ]
    )
    // {
      description = "JSON value";
    };
in
{
  options.ravnix.antigravity = {
    enable = mkOption {
      type = types.bool;
      default = false;
      description = ''
        Install Google's Antigravity CLI (`agy`) on this host, keep its
        self-updater off, and let ravnix manage its settings, permissions,
        rules, skills and MCP servers. Off by default: nothing under
        `~/.gemini` is written and the cleanup steps still run.
      '';
    };

    pins = mkOption {
      type = types.nullOr types.path;
      default = null;
      description = ''
        A pin file for the CLI and the App, `{ "cli": { … }, "app": { … } }`,
        each `{ version; url; sha512; }`, as the private flake's update timer
        keeps it. Null uses ravnix's own pins in `packages/antigravity-cli`
        and `packages/antigravity-app`.
      '';
    };

    settings = mkOption {
      type = types.attrsOf json;
      default = { };
      description = ''
        The keys merged into `~/.gemini/antigravity-cli/settings.json` at
        every switch, each the JSON value of one setting. Objects merge
        deeply, and each other declared key replaces the file's value (whole
        arrays included), while an undeclared key stays as Antigravity or
        the user left it. The three permission lists
        `permissions.{allow,ask,deny}` merge by rule: ravnix records what it
        declared last in `$XDG_STATE_HOME/ravnix/antigravity-settings.json`
        and on a switch replaces its old rules with its new ones, keeping the
        user's own rules in their order. ravnix sets `colorScheme =
        "terminal"` and `toolPermission = "always-proceed"` as defaults.
      '';
    };

    userInstructions = mkOption {
      type = types.nullOr (types.either types.path types.str);
      default = null;
      description = ''
        The user's own instructions for Antigravity, written to
        `~/.gemini/GEMINI.md`. The rules module sets the default to
        ravnix's preamble followed by `ravnix.claude.userInstructions`.
      '';
    };

    permissions = mkOption {
      type = types.submodule {
        options = {
          allow = mkOption {
            type = types.listOf types.str;
            default = [ ];
            description = "Rules Antigravity may run without asking.";
          };
          ask = mkOption {
            type = types.listOf types.str;
            default = [ ];
            description = "Rules Antigravity asks the user about.";
          };
          deny = mkOption {
            type = types.listOf types.str;
            default = [ ];
            description = "Rules Antigravity refuses.";
          };
        };
      };
      default = { };
      description = ''
        Antigravity's permission rules, by decision, in Antigravity's own
        rule syntax; the permissions module merges them into the settings'
        `permissions`.
      '';
    };

    mcpServers = mkOption {
      type = types.attrsOf json;
      default = { };
      description = ''
        The MCP servers Antigravity knows in every project, by name, each in
        Antigravity's `mcp_config.json` shape. The MCP module sets the
        default to a translation of `ravnix.claude.mcpServers`. A stdio
        server whose command is the bare `ravnix-mcp-bridge` runs the
        bridge by its store path, built with `programs.rbw.package` when
        `programs.rbw` is enabled and with ravnix's rbw-ng otherwise, so a
        server that needs a token from the vault can be added here as
        `--token-var NAME --url URL [--header KEY VALUE]...`. Define an
        addition at the default's priority (`lib.mkDefault`) to merge it with
        the translation; a plain definition replaces it.
      '';
    };

    plugins = mkOption {
      type = types.listOf types.path;
      default = [ ];
      defaultText = lib.literalExpression ''
        every plugin of ravnix's galdr-marketplace that enabledPlugins turns
        on for Claude
      '';
      description = ''
        Plugin directories to install into Antigravity from the store, each
        a store path with a plugin manifest. This is the full list: the
        default is every plugin of galdr's marketplace that `enabledPlugins`
        turns on for Claude, and setting it replaces that list. Use
        `extraPlugins` to install directories beside the list instead. At
        activation each listed plugin is installed with
        `agy plugin install <path>` over whatever is there, and a plugin
        ravnix installed that is no longer listed is removed with
        `agy plugin uninstall <name>`. A plugin neither listed nor recorded
        in the state file is the user's and stays.
      '';
    };

    extraPlugins = mkOption {
      type = types.listOf types.path;
      default = [ ];
      description = ''
        Plugin directories to install into Antigravity in addition to
        `plugins`, each a store path with a plugin manifest. Empty installs
        none. They follow the same install, update and removal rules as
        `plugins`.
      '';
    };

    projectMcpServers = mkOption {
      type = types.attrsOf (types.attrsOf json);
      default = { };
      description = ''
        The MCP servers Antigravity knows in one project only, by the
        project's absolute directory and then by server name. The MCP module
        sets the default to a translation of `ravnix.claude.projectMcpServers`
        and writes them to the project's `.agents/mcp_config.json`. A bare
        `ravnix-mcp-bridge` command gets the bridge's store path here as in
        `mcpServers`, and an addition defined with `lib.mkDefault` merges with
        the translation; a plain definition replaces it.
      '';
    };

    app = {
      enable = mkOption {
        type = types.bool;
        default = false;
        description = ''
          Install the Antigravity desktop App on the laptop shape
          (modules/desktop/antigravity-app.nix). Off by default.
        '';
      };
    };
  };
}
