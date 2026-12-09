# galdr as Claude Code's marketplace, where ravnix.claude.galdr.enable is
# set: the store copy that lib/galdr-marketplace.nix builds from the pinned
# galdr and its leaves (packages.galdr-marketplace), or a checkout of galdr
# while galdr itself is being worked on.
#
# The settings go in through home-manager's merge of the mutable settings
# file (claude-code.nix says why it is mutable): extraKnownMarketplaces.galdr
# and enabledPlugins."<name>@galdr" for every plugin of the marketplace:
# true for each of ravnix.claude.galdr.plugins, false for the rest. The
# merge is recursive and replaces only these keys, so the marketplaces and
# plugins Claude Code or the user add, its model and its permissions stay as
# they are at every switch. Beside them, enabledPlugins."<name>@synced" is
# false for each of ravnix.claude.galdr.plugins, so the copy claude.ai syncs
# does not load a second time. It also never removes a key, so a plugin dropped
# from the list would stay true in the file for good; hence the false.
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
# merge, which is when the old value can still be read. Claude Code writes
# settings.json at any time, so ravnixGaldrSettings changes it as
# sync-hooks.sh does, through claude/settings/cas.sh: under Claude Code's
# lock, with a compare before the move, and keeping the file's mode.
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
  lintPath = "${link}/plugins/ai-memory/skills/ai-memory/scripts/lint.py";
  mimirCheck = "${link}/plugins/mimir/skills/mimir/scripts/check.py";
  checkout = if cfg.checkout == null then "" else cfg.checkout;
  settingsFile = lib.escapeShellArg "${config.programs.claude-code.configDir}/settings.json";
  jq = lib.getExe pkgs.jq;
  # The steps of claude-code.nix and the cas.sh they share.
  steps = import ../../claude/settings { inherit lib; };
  # restore SETTINGS KEPT STORE: sets settings.json's galdr marketplace to
  # the JSON KEPT, or takes it out where KEPT is null.
  restore = pkgs.writeShellScript "ravnix-galdr-restore" ''
    set -u
    export PATH=${
      lib.makeBinPath [
        pkgs.coreutils
        pkgs.diffutils
        pkgs.jq
      ]
    }''${PATH:+:$PATH}
    file=$1 kept=$2 store=$3
    fail() {
      printf 'ravnix: cannot put back the galdr marketplace in %s: %s\n' "$file" "$1" >&2
      exit 1
    }
    . ${steps}/cas.sh || fail "cannot load ${steps}/cas.sh"
    cas_resolve "$file" "$store" || exit 0
    [[ -e $cas_target ]] || exit 0
    cas_apply "$file" \
      'if $kept == null then del(.extraKnownMarketplaces.galdr) else .extraKnownMarketplaces.galdr = $kept end' \
      --argjson kept "$kept"
  '';
in
{
  imports = [ ../options/claude-galdr.nix ];

  config = lib.mkIf cfg.enable {
    programs.claude-code.settings = {
      extraKnownMarketplaces.galdr.source = {
        source = "directory";
        path = link;
      };
      enabledPlugins =
        lib.mapAttrs' (name: on: lib.nameValuePair "${name}@galdr" on) (
          lib.genAttrs store.plugins (_: false) // lib.genAttrs cfg.plugins (_: true)
        )
        # claude.ai syncs its own copy of an enabled plugin as "<name>@synced",
        # and Claude Code loads that beside the local one, so every skill
        # would load twice. Each plugin installed here has its synced copy
        # switched off (code.claude.com/docs/en/plugins/loading, "Control
        # which synced plugins load").
        // lib.mapAttrs' (name: _: lib.nameValuePair "${name}@synced" false) (lib.genAttrs cfg.plugins (_: null));
    };

    # galdr's journal, ai-memory and handoff hooks run `python3 -B …`, and
    # the skills `python3 scripts/…`, from Claude Code's PATH; without a
    # python3 there the hooks do nothing without a word.
    # prose-check's spelling pass, when LanguageTool is off, runs
    # `hunspell -d en_US -a` from the PATH and skips without a word when
    # there is none.
    home.packages = [
      pkgs.python3
    ]
    ++ lib.optional (lib.elem "prose" cfg.plugins) (pkgs.hunspell.withDicts (d: [ d.en_US ]));

    # Where the ai-memory lint is, for vault-check and claude-telemetry: the
    # skill no longer sits in ~/.claude/skills, it comes with the marketplace.
    # The login shell and the user manager (the telemetry timers) both get it.
    home.sessionVariables.AI_MEMORY_LINT = lintPath;
    systemd.user.sessionVariables.AI_MEMORY_LINT = lintPath;
    # The same for vault-check's mimir check, whose ERRORs count toward its gate.
    home.sessionVariables.MIMIR_CHECK = mimirCheck;
    systemd.user.sessionVariables.MIMIR_CHECK = mimirCheck;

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
        else
          ${restore} ${settingsFile} "$galdrKept" ${builtins.storeDir}
        fi
      fi
      unset galdrKept
    '';
  };
}
