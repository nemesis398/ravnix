# galdr as Claude Code's marketplace in a home-manager configuration built
# from the template's me.nix (modules/common/claude-galdr.nix). The evaluated
# options are checked here; the activation's steps run in the sandbox, as
# tests/claude/home.nix runs them, on a home under the build directory:
#   - after a switch settings.json knows the galdr marketplace, a directory
#     source at the stable link the step points, and enables the eleven plugins;
#   - Claude Code's own writes between two switches (a model, a marketplace
#     and a plugin of another source) survive the next one, and galdr's keys
#     are still there (Review Focus 1);
#   - a switch with two plugins after one with eleven sets the other nine
#     false (the merge removes no key) and leaves a foreign plugin alone;
#   - with ravnix.claude.galdr.checkout naming a checkout, the link points
#     there; naming a missing path, the switch exits 0, warns once naming the
#     path, and the link points at the store marketplace (Review Focus 4);
#   - where the link's path is a real directory, the switch exits 0, warns
#     once naming it, leaves it as it is, and leaves settings.json's galdr
#     marketplace as it was, through cas.sh: the file keeps its mode 600,
#     and a write Claude Code makes under its lock during the step is kept;
#   - a NixOS evaluation (the private flake's me.nix) sees the options too.
{
  self,
  inputs,
  pkgs,
  lib,
  system,
  ...
}:
let
  user = {
    home = {
      username = "alice";
      homeDirectory = "/home/alice";
      stateVersion = "26.05";
    };
  };
  hm =
    modules:
    inputs.home-manager.lib.homeManagerConfiguration {
      inherit pkgs;
      modules = [
        self.homeModules.options
        ../../templates/default/me.nix
        user
        { warnings = lib.mkForce [ ]; }
        self.homeModules.claude-code
      ]
      ++ modules;
    };
  withGaldr =
    extra:
    hm [
      {
        ravnix.claude.galdr = {
          enable = true;
        }
        // extra;
      }
    ];

  home = withGaldr { };
  checkoutAt = "/home/alice/Git/galdr";
  missingAt = "/home/alice/Git/no-such-galdr";
  checkout = withGaldr { checkout = checkoutAt; };
  missing = withGaldr { checkout = missingAt; };
  two = withGaldr {
    plugins = [
      "galdr"
      "prose"
    ];
  };
  off = hm [ ];
  nixos = inputs.nixpkgs.lib.nixosSystem {
    modules = [
      self.nixosModules.options
      ../../templates/default/me.nix
      {
        nixpkgs.hostPlatform = system;
        ravnix.claude.galdr = {
          enable = true;
          checkout = checkoutAt;
        };
      }
    ];
  };

  cfg = home.config.ravnix.claude.galdr;
  inherit (home.config.programs.claude-code) settings;
  store = self.packages.${system}.galdr-marketplace;
  link = "/home/alice/.local/state/ravnix/galdr-marketplace";
  eleven = [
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
  # In the marketplace, off in the default list: set false, with no @synced entry.
  others = [
    "ariadne"
    "brokkr"
    "diagram"
    "saga"
  ];

  galdrOf = lib.flip (suffix: lib.filterAttrs (n: _: lib.hasSuffix suffix n));

  checks = [
    {
      name = "galdr is off by default, and on lists all eleven plugins with no checkout";
      ok = !off.config.ravnix.claude.galdr.enable && cfg.plugins == eleven && cfg.checkout == null;
    }
    {
      name = "ravnix.claude.galdr.marketplace is the stable link, whatever the checkout";
      ok =
        cfg.marketplace == link
        && checkout.config.ravnix.claude.galdr.marketplace == link
        && missing.config.ravnix.claude.galdr.marketplace == link;
    }
    {
      name = "the settings name the marketplace at the link and enable the eleven plugins";
      ok =
        settings.extraKnownMarketplaces == {
          galdr.source = {
            source = "directory";
            path = link;
          };
        }
        &&
          settings.enabledPlugins == lib.genAttrs (map (n: "${n}@galdr") eleven) (_: true)
          // lib.genAttrs (map (n: "${n}@galdr") others) (_: false)
          // lib.genAttrs (map (n: "${n}@synced") eleven) (_: false);
    }
    {
      name = "every plugin installed locally has its @synced entry false, so claude.ai's copy never loads twice";
      ok =
        galdrOf home.config.programs.claude-code.settings.enabledPlugins "@synced"
        == lib.genAttrs (map (n: "${n}@synced") eleven) (_: false)
        # the marketplace's own list: a plugin added there and installed
        # locally cannot go without its entry
        &&
          galdrOf (withGaldr { plugins = store.plugins; }).config.programs.claude-code.settings.enabledPlugins
            "@synced" == lib.genAttrs (map (n: "${n}@synced") store.plugins) (_: false)
        &&
          galdrOf two.config.programs.claude-code.settings.enabledPlugins "@synced" == {
            "galdr@synced" = false;
            "prose@synced" = false;
          };
    }
    {
      name = "a shorter plugin list enables only those, and sets the rest false";
      ok =
        galdrOf two.config.programs.claude-code.settings.enabledPlugins "@galdr"
        == lib.genAttrs (map (n: "${n}@galdr") (eleven ++ others)) (
          n: n == "galdr@galdr" || n == "prose@galdr"
        );
    }
    {
      name = "on, AI_MEMORY_LINT names galdr's lint through the link, for the shell and the user manager";
      ok =
        home.config.home.sessionVariables.AI_MEMORY_LINT
        == "${link}/plugins/ai-memory/skills/ai-memory/scripts/lint.py"
        &&
          home.config.systemd.user.sessionVariables.AI_MEMORY_LINT
          == home.config.home.sessionVariables.AI_MEMORY_LINT
        && !(off.config.home.sessionVariables ? AI_MEMORY_LINT);
    }
    {
      name = "on, MIMIR_CHECK names galdr's mimir check through the link, for the shell and the user manager";
      ok =
        home.config.home.sessionVariables.MIMIR_CHECK
        == "${link}/plugins/mimir/skills/mimir/scripts/check.py"
        &&
          home.config.systemd.user.sessionVariables.MIMIR_CHECK
          == home.config.home.sessionVariables.MIMIR_CHECK
        && !(off.config.home.sessionVariables ? MIMIR_CHECK);
    }
    {
      name = "off, there is neither marketplace, plugin nor step";
      ok =
        !(off.config.programs.claude-code.settings ? extraKnownMarketplaces)
        && !(off.config.programs.claude-code.settings ? enabledPlugins)
        && !(off.config.home.activation ? ravnixGaldrMarketplace);
    }
    {
      name = "a NixOS evaluation sees ravnix.claude.galdr, with no link";
      # Without the options, the evaluation throws that they do not exist.
      ok =
        let
          seen = builtins.tryEval (
            nixos.config.ravnix.claude.galdr.enable
            && nixos.config.ravnix.claude.galdr.checkout == checkoutAt
            && nixos.config.ravnix.claude.galdr.marketplace == null
          );
        in
        seen.success && seen.value;
    }
    {
      name = "a relative checkout is refused";
      ok =
        !(builtins.tryEval (withGaldr { checkout = "Git/galdr"; }).config.ravnix.claude.galdr.checkout)
        .success;
    }
  ];
in
pkgs.runCommand "claude-galdr-home"
  {
    nativeBuildInputs = [
      pkgs.coreutils
      pkgs.gnugrep
      pkgs.jq
    ];
  }
  ''
    set +e
    fail=0
    check() {
      if [ "$2" = 0 ]; then echo "  ok   $1"; else echo "  FAIL $1"; fail=1; fi
    }
    ${lib.concatMapStrings (c: ''
      check ${lib.escapeShellArg c.name} ${if c.ok then "0" else "1"}
    '') checks}

    # steps <activation> <name>...: the named steps of its activate script.
    steps() {
      local activate=$1/activate name
      shift
      echo 'errorEcho() { echo "$@" >&2; }'
      echo 'warnEcho() { echo "$@" >&2; }'
      for name; do
        awk -v s="$name" '
          $0 == "_iNote \"Activating %s\" \"" s "\"" { on = 1; next }
          on && /^_iNote "Activating %s"/ { exit }
          on' "$activate"
      done
    }
    # switch <activation>: the settings steps, with /home/alice moved here.
    h=$PWD/home/alice
    sf=$h/.claude/settings.json
    switch() {
      local script
      script=$(steps "$1" ravnixGaldrMarketplace claudeCodeSettings ravnixClaudeHooks ravnixGaldrSettings)
      [ -n "$script" ] || return 1
      ${lib.getExe pkgs.bash} -eu -o pipefail -c "''${script//\/home\/alice/$h}"
    }
    mkdir -p "$h/.claude"
    want=$(jq -cSn '[$ARGS.positional[] | {key: "\(.)@galdr", value: true}] | from_entries
      + ([$off[] | {key: "\(.)@galdr", value: false}] | from_entries)' --argjson off '${builtins.toJSON others}' --args ${lib.escapeShellArgs eleven})
    wantAll=$(jq -cSn '[$ARGS.positional[] | {key: "\(.)@galdr", value: true}, {key: "\(.)@synced", value: false}] | from_entries
      + ([$off[] | {key: "\(.)@galdr", value: false}] | from_entries)' --argjson off '${builtins.toJSON others}' --args ${lib.escapeShellArgs eleven})

    switch ${home.activationPackage} 2>err.log
    rc=$?
    cat err.log
    jq -c '{extraKnownMarketplaces, enabledPlugins}' "$sf"
    [ "$rc" = 0 ] &&
      [ "$(jq -cS '.extraKnownMarketplaces.galdr' "$sf")" = '{"source":{"path":"${link}","source":"directory"}}' ] &&
      [ "$(jq -cS '.enabledPlugins' "$sf")" = "$wantAll" ] &&
      [ "$(jq -cS '.enabledPlugins | with_entries(select(.key | endswith("@synced")))' "$sf")" = "$(jq -cSn '[$ARGS.positional[] | {key: "\(.)@synced", value: false}] | from_entries' --args ${lib.escapeShellArgs eleven})" ] &&
      [ "$(readlink "$h/.local/state/ravnix/galdr-marketplace")" = ${store} ] &&
      [ ! -s err.log ]
    check "a first switch writes the marketplace and the eleven plugins, linked to the store" $?

    # What Claude Code writes between two switches.
    jq '.model = "x"
      | .extraKnownMarketplaces.other = {source: {source: "github", repo: "example/other"}}
      | .enabledPlugins["superpowers@claude-plugins-official"] = true' "$sf" >tmp.json && mv tmp.json "$sf"
    switch ${home.activationPackage}
    [ $? = 0 ] &&
      [ "$(jq -r .model "$sf")" = x ] &&
      [ "$(jq -r .extraKnownMarketplaces.other.source.repo "$sf")" = example/other ] &&
      [ "$(jq -r '.enabledPlugins["superpowers@claude-plugins-official"]' "$sf")" = true ] &&
      [ "$(jq -r .extraKnownMarketplaces.galdr.source.path "$sf")" = ${link} ] &&
      [ "$(jq -cS '.enabledPlugins | with_entries(select(.key | endswith("@galdr")))' "$sf")" = "$want" ]
    check "a second switch keeps Claude Code's model, marketplace and plugin, and galdr's keys" $?

    # From eleven plugins to two; the @synced entries stay false (the merge
    # removes no key, and a dropped plugin's synced copy is no more wanted).
    wantSynced=$(jq -cSn '[$ARGS.positional[] | {key: "\(.)@synced", value: false}] | from_entries' --args ${lib.escapeShellArgs eleven})
    want2=$(jq -cSn '[$ARGS.positional[] | {key: "\(.)@galdr", value: (. == "galdr" or . == "prose")}] | from_entries' --args ${
      lib.escapeShellArgs (eleven ++ others)
    })
    switch ${two.activationPackage}
    [ $? = 0 ] &&
      [ "$(jq -cS '.enabledPlugins | with_entries(select(.key | endswith("@galdr")))' "$sf")" = "$want2" ] &&
      [ "$(jq '[.enabledPlugins | to_entries[] | select(.key | endswith("@galdr")) | select(.value == false)] | length' "$sf")" = 13 ] &&
      [ "$(jq -cS '.enabledPlugins | with_entries(select(.key | endswith("@synced")))' "$sf")" = "$wantSynced" ] &&
      [ "$(jq -r '.enabledPlugins["superpowers@claude-plugins-official"]' "$sf")" = true ]
    check "a switch with two plugins after eleven sets the thirteen others false, and keeps a foreign plugin" $?

    # Development mode: a checkout that is there.
    mkdir -p "$h/Git/galdr/.claude-plugin"
    echo '{"name":"galdr","plugins":[]}' >"$h/Git/galdr/.claude-plugin/marketplace.json"
    switch ${checkout.activationPackage} 2>err.log
    rc=$?
    [ "$rc" = 0 ] && [ "$(readlink "$h/.local/state/ravnix/galdr-marketplace")" = "$h/Git/galdr" ] &&
      [ "$(jq -r .extraKnownMarketplaces.galdr.source.path "$sf")" = ${link} ] && [ ! -s err.log ]
    check "with a checkout that exists, the marketplace is the checkout" $?

    # Development mode on a host without the checkout.
    switch ${missing.activationPackage} 2>err.log
    rc=$?
    cat err.log
    [ "$rc" = 0 ] &&
      [ "$(wc -l <err.log)" = 1 ] &&
      grep -qF "$h/Git/no-such-galdr" err.log &&
      [ "$(readlink "$h/.local/state/ravnix/galdr-marketplace")" = ${store} ]
    check "with a missing checkout the switch exits 0, warns once naming it, and uses the store" $?

    # A real directory where the link goes, and a galdr marketplace of the
    # user's own in the settings.
    l=$h/.local/state/ravnix/galdr-marketplace
    rm "$l" && mkdir "$l" && touch "$l/mine"
    jq '.extraKnownMarketplaces.galdr = {source: {source: "directory", path: "/elsewhere"}}' "$sf" >tmp.json && mv tmp.json "$sf"
    chmod 600 "$sf"
    switch ${home.activationPackage} 2>err.log
    rc=$?
    cat err.log
    [ "$rc" = 0 ] &&
      [ "$(stat -c %a "$sf")" = 600 ] &&
      [ "$(wc -l <err.log)" = 1 ] &&
      grep -qF "$l" err.log &&
      [ -d "$l" ] && [ ! -L "$l" ] && [ -e "$l/mine" ] &&
      [ "$(jq -cS '.extraKnownMarketplaces.galdr' "$sf")" = '{"source":{"path":"/elsewhere","source":"directory"}}' ] &&
      [ "$(jq -cS '.enabledPlugins | with_entries(select(.key | endswith("@galdr")))' "$sf")" = "$want" ]
    check "a directory at the link is left, named once, and the settings' marketplace kept, mode 600" $?

    # The step that puts it back, while Claude Code holds its lock: it read
    # the file as the merge left it and writes its own change half a second
    # later, in place. The step waits for the lock and changes what Claude
    # Code wrote.
    jq '.extraKnownMarketplaces.galdr.source.path = "${link}"' "$sf" >tmp.json && cat tmp.json >"$sf"
    mkdir "$sf.lock"
    ( read=$(cat "$sf"); sleep 0.5; jq '.model = "during"' <<<"$read" >"$sf"; rmdir "$sf.lock" ) &
    script=$(steps ${home.activationPackage} ravnixGaldrSettings)
    galdrKept='{"source":{"source":"directory","path":"/elsewhere"}}' \
      ${lib.getExe pkgs.bash} -eu -o pipefail -c "''${script//\/home\/alice/$h}" 2>err.log
    rc=$?
    wait
    cat err.log
    [ "$rc" = 0 ] && [ -n "$script" ] &&
      [ "$(jq -r .model "$sf")" = during ] &&
      [ "$(jq -r .extraKnownMarketplaces.galdr.source.path "$sf")" = /elsewhere ] &&
      [ "$(stat -c %a "$sf")" = 600 ] && [ ! -e "$sf.lock" ]
    check "putting the marketplace back waits for Claude Code's lock and keeps its write" $?

    # The same, on a first switch, with no galdr marketplace in the settings.
    jq 'del(.extraKnownMarketplaces.galdr)' "$sf" >tmp.json && mv tmp.json "$sf"
    switch ${home.activationPackage} 2>err.log
    [ $? = 0 ] && [ -e "$l/mine" ] && [ "$(jq -c '.extraKnownMarketplaces | has("galdr")' "$sf")" = false ]
    check "a directory at the link with no galdr marketplace adds none" $?

    [ "$fail" = 0 ] && touch "$out"
  ''
