# galdr as Claude Code's marketplace (modules/common/claude-galdr.nix): on or
# off, which of its plugins Claude Code enables, and a checkout of galdr to
# use instead of the pinned store copy while galdr itself is being worked on.
{ config, lib, ... }:
{
  options.ravnix.claude.galdr = {
    enable = lib.mkEnableOption "galdr, pinned in the store, as Claude Code's marketplace `galdr`";

    plugins = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [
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
      description = ''
        The plugins of the galdr marketplace that Claude Code enables, as
        `<name>@galdr` in its settings. Plugins of other marketplaces are
        not touched.
      '';
    };

    checkout = lib.mkOption {
      type = lib.types.nullOr (lib.types.strMatching "/.*");
      default = null;
      description = ''
        An absolute path to a checkout of galdr, as a string, which Claude
        Code then uses as the marketplace instead of the store copy. It is
        a fact of the host: where the path holds no
        .claude-plugin/marketplace.json at activation, the switch warns and
        uses the store copy.
      '';
    };

    marketplace = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      readOnly = true;
      # The same file declares the options for NixOS, which has no home and
      # so no link: null there.
      default =
        let
          state = config.xdg.stateHome or null;
        in
        if state == null then null else "${state}/ravnix/galdr-marketplace";
      defaultText = lib.literalExpression ''"''${config.xdg.stateHome}/ravnix/galdr-marketplace"'';
      description = ''
        The marketplace in use: a link that the activation points at the
        checkout or at the store copy. Read it for a path into a plugin,
        such as `''${marketplace}/plugins/galdr/statusline/statusline.sh`.
      '';
    };
  };
}
