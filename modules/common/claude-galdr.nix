# galdr as Claude Code's marketplace, where ravnix.claude.galdr.enable is
# set: the store copy that lib/galdr-marketplace.nix builds from the pinned
# galdr and its leaves (packages.galdr-marketplace), or a checkout of galdr
# while galdr itself is being worked on.
#
# The settings go in through home-manager's merge of the mutable settings
# file (claude-code.nix says why it is mutable): extraKnownMarketplaces.galdr
# and enabledPlugins."<name>@galdr" for each of ravnix.claude.galdr.plugins.
# The merge is recursive and replaces only these keys, so the marketplaces
# and plugins Claude Code or the user add, its model and its permissions
# stay as they are at every switch.
#
# Why the marketplace is a link: whether the checkout is there is a fact of
# the host, known at activation and not at evaluation (the checkout lives on
# one host and not on the other, from the same configuration). So the
# settings name one fixed path, ravnix.claude.galdr.marketplace, and the
# step ravnixGaldrMarketplace points it at the checkout when that holds a
# .claude-plugin/marketplace.json, and at the store copy otherwise, with one
# warning naming the missing checkout and never a failed switch. Writing
# both into the settings and picking one would leave every other reader of
# the path (the status line, which reads it too) to make the same choice
# again; the link makes it once.
#
# Where the link's path is a real directory or file, the step leaves it: it
# could be the user's own, so it warns once naming it and links nothing, and
# ravnixGaldrSettings puts settings.json's galdr marketplace back as it was
# before the merge (or takes it out if there was none), so the settings never
# name a path the step did not make. The step therefore runs before the
# merge, which is when the old value can still be read.
#
# Why the store copy and not galdr's own marketplace.json: that one points
# Claude Code at GitHub for each leaf, and Claude Code would fetch whatever
# is there. The store copy is the pinned one, and needs no network.
#
# This file is a function of the flake, which builds the store copy; the
# flake's homeModules.claude-code imports it.
{ self }:
{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.ravnix.claude.galdr;
  store = self.packages.${pkgs.stdenv.hostPlatform.system}.galdr-marketplace;
  link = cfg.marketplace;
  checkout = if cfg.checkout == null then "" else cfg.checkout;
  settingsFile = lib.escapeShellArg "${config.programs.claude-code.configDir}/settings.json";
  jq = lib.getExe pkgs.jq;
in
{
  imports = [ ../options/claude-galdr.nix ];

  config = lib.mkIf cfg.enable {
    programs.claude-code.settings = {
      extraKnownMarketplaces.galdr.source = {
        source = "directory";
        path = link;
      };
      enabledPlugins = lib.genAttrs (map (name: "${name}@galdr") cfg.plugins) (_: true);
    };

    home.activation.ravnixGaldrMarketplace =
      lib.hm.dag.entryBetween [ "claudeCodeSettings" ] [ "linkGeneration" ]
        ''
          galdrTarget=${store}
          galdrCheckout=${lib.escapeShellArg checkout}
          galdrLink=${lib.escapeShellArg link}
          galdrKept=
          if [[ -n $galdrCheckout ]]; then
            if [[ -f $galdrCheckout/.claude-plugin/marketplace.json ]]; then
              galdrTarget=$galdrCheckout
            else
              warnEcho "ravnix.claude.galdr.checkout: $galdrCheckout holds no .claude-plugin/marketplace.json; Claude Code gets the store marketplace instead"
            fi
          fi
          if [[ -e $galdrLink && ! -L $galdrLink ]]; then
            warnEcho "ravnix.claude.galdr: $galdrLink is there and is not a link; it is left as it is, and Claude Code's galdr marketplace is not changed"
            galdrKept=null
            if [[ -f ${settingsFile} ]]; then
              galdrKept=$(${jq} -c '.extraKnownMarketplaces.galdr // null' ${settingsFile})
            fi
          elif [[ -v DRY_RUN ]]; then
            echo "Would link $galdrLink to $galdrTarget"
          else
            mkdir -p "$(dirname "$galdrLink")"
            ln -sfnT "$galdrTarget" "$galdrLink"
          fi
          unset galdrTarget galdrCheckout galdrLink
        '';

    # The settings' galdr marketplace as it was, where the step above left
    # the link's path alone.
    home.activation.ravnixGaldrSettings = lib.hm.dag.entryAfter [ "claudeCodeSettings" ] ''
      if [[ -n ''${galdrKept-} ]]; then
        if [[ -v DRY_RUN ]]; then
          echo "Would put back the galdr marketplace in ${settingsFile}"
        elif [[ -f ${settingsFile} ]]; then
          ${jq} --argjson kept "$galdrKept" \
            'if $kept == null then del(.extraKnownMarketplaces.galdr) else .extraKnownMarketplaces.galdr = $kept end' \
            ${settingsFile} >${settingsFile}.ravnix-galdr
          mv ${settingsFile}.ravnix-galdr ${settingsFile}
        fi
      fi
      unset galdrKept
    '';
  };
}
