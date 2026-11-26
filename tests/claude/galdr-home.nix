# galdr as Claude Code's marketplace in a home-manager configuration built
# from the template's me.nix (modules/common/claude-galdr.nix). The evaluated
# options are checked here; the activation's steps run in the sandbox, as
# tests/claude/home.nix runs them, on a home under the build directory:
#   - after a switch settings.json knows the galdr marketplace, a directory
#     source at the stable link the step points, and enables the ten plugins;
#   - Claude Code's own writes between two switches (a model, a marketplace
#     and a plugin of another source) survive the next one, and galdr's keys
#     are still there (Review Focus 1);
#   - with ravnix.claude.galdr.checkout naming a checkout, the link points
#     there; naming a missing path, the switch exits 0, warns once naming the
#     path, and the link points at the store marketplace (Review Focus 4).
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
  withGaldr = extra: hm [ { ravnix.claude.galdr = { enable = true; } // extra; } ];

  home = withGaldr { };
  checkoutAt = "/home/alice/Git/galdr";
  missingAt = "/home/alice/Git/no-such-galdr";
  checkout = withGaldr { checkout = checkoutAt; };
  missing = withGaldr { checkout = missingAt; };
  off = hm [ ];

  cfg = home.config.ravnix.claude.galdr;
  inherit (home.config.programs.claude-code) settings;
  store = self.packages.${system}.galdr-marketplace;
  link = "/home/alice/.local/state/ravnix/galdr-marketplace";
  ten = [
    "galdr"
    "lead"
    "prose"
    "conventional-commits"
    "handoff"
    "journal"
    "ai-memory"
    "simplify-changes"
    "conscience"
    "obsidian"
  ];

  checks = [
    {
      name = "galdr is off by default, and on lists all ten plugins with no checkout";
      ok = !off.config.ravnix.claude.galdr.enable && cfg.plugins == ten && cfg.checkout == null;
    }
    {
      name = "ravnix.claude.galdr.marketplace is the stable link, whatever the checkout";
      ok =
        cfg.marketplace == link
        && checkout.config.ravnix.claude.galdr.marketplace == link
        && missing.config.ravnix.claude.galdr.marketplace == link;
    }
    {
      name = "the settings name the marketplace at the link and enable the ten plugins";
      ok =
        settings.extraKnownMarketplaces == {
          galdr.source = {
            source = "directory";
            path = link;
          };
        }
        && settings.enabledPlugins == lib.genAttrs (map (n: "${n}@galdr") ten) (_: true);
    }
    {
      name = "a shorter plugin list enables only those";
      ok =
        (withGaldr {
          plugins = [
            "galdr"
            "prose"
          ];
        }).config.programs.claude-code.settings.enabledPlugins == {
          "galdr@galdr" = true;
          "prose@galdr" = true;
        };
    }
    {
      name = "off, there is neither marketplace, plugin nor step";
      ok =
        !(off.config.programs.claude-code.settings ? extraKnownMarketplaces)
        && !(off.config.programs.claude-code.settings ? enabledPlugins)
        && !(off.config.home.activation ? ravnixGaldrMarketplace);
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
      script=$(steps "$1" claudeCodeSettings ravnixClaudeHooks ravnixGaldrMarketplace)
      [ -n "$script" ] || return 1
      ${lib.getExe pkgs.bash} -eu -o pipefail -c "''${script//\/home\/alice/$h}"
    }
    mkdir -p "$h/.claude"
    want=$(jq -cSn '[$ARGS.positional[] | {key: "\(.)@galdr", value: true}] | from_entries' --args ${lib.escapeShellArgs ten})

    switch ${home.activationPackage} 2>err.log
    rc=$?
    cat err.log
    jq -c '{extraKnownMarketplaces, enabledPlugins}' "$sf"
    [ "$rc" = 0 ] &&
      [ "$(jq -cS '.extraKnownMarketplaces.galdr' "$sf")" = '{"source":{"path":"${link}","source":"directory"}}' ] &&
      [ "$(jq -cS '.enabledPlugins' "$sf")" = "$want" ] &&
      [ "$(readlink "$h/.local/state/ravnix/galdr-marketplace")" = ${store} ] &&
      [ ! -s err.log ]
    check "a first switch writes the marketplace and the ten plugins, linked to the store" $?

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

    [ "$fail" = 0 ] && touch "$out"
  ''
