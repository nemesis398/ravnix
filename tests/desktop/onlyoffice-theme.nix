# ONLYOFFICE's interface theme (modules/desktop/onlyoffice): the file that a
# host with the desktop links into uithemes/, and the step that selects it.
#
#   - The file is JSON that ONLYOFFICE accepts: id `ravnix`, a name, type
#     `dark`, and every key of `colors` made of [\w-] only (cthemes.cpp
#     refuses the theme otherwise).
#   - The roles are where docs/style.md puts them: Text, Base, Mantle, the
#     Surface0 wash, Surface1, Surface2, the accent, Crust on the accent, Red
#     for an error, the document page white.
#   - Every value is opaque and from the theme module: a palette color, white
#     for the page, the font, or one of the few non-colors (0, 1, none, line,
#     light, 2px). No rgba(), no transparent, no hex of ONLYOFFICE's own.
#   - Teal as the accent changes the accent's keys and nothing else.
#   - Nothing is left to a stock theme: every color variable of the
#     editors' Dark and Night blocks and the start page's dark block in the
#     installed ONLYOFFICE, and every key of the window's dark theme, is set.
#     An ONLYOFFICE update that adds a color fails here and names it.
#   - ravnix.apps.onlyofficeTemplates links the directory of templates to the
#     user's folder itself, not to a copy; without it there is no link, and a
#     path that leaves the home directory is refused.
#   - ravnix.apps.onlyofficeFonts changes the wrapper, which holds the fonts,
#     and not the program in it, which would be a rebuild of 1.3 GB.
#   - The activation step runs onlyoffice-select-theme on the user's
#     DesktopEditors.conf with ravnix.json.
{
  self,
  inputs,
  pkgs,
  lib,
  system,
  ...
}:
let
  hostModules = import ../flake/helpers/host-modules.nix { inherit lib; };
  mkHost =
    extra:
    inputs.nixpkgs.lib.nixosSystem {
      inherit system;
      modules = hostModules ++ [ self.nixosModules.desktop ] ++ extra;
    };
  mauve = mkHost [ ];
  teal = mkHost [ { ravnix.theme.accent = lib.mkForce "teal"; } ];

  templates =
    folder: mkHost [ { ravnix.apps.onlyofficeTemplates = lib.mkForce folder; } ];
  officeOf =
    h: lib.findFirst (p: lib.getName p == "onlyoffice-desktopeditors") null h.config.environment.systemPackages;
  withFont = mkHost [ { ravnix.apps.onlyofficeFonts = [ pkgs.libre-baskerville ]; } ];
  linkOf = h: (hmOf h).xdg.dataFile."onlyoffice/desktopeditors/templates".source or null;
  linked = templates "Files/My templates";
  refused =
    folder:
    !(builtins.tryEval (templates folder).config.ravnix.apps.onlyofficeTemplates).success;

  hmOf = h: h.config.home-manager.users.${h.config.ravnix.user.username};
  themeOf =
    name: h:
    pkgs.writeText "${name}.json" (hmOf h).xdg.dataFile."onlyoffice/desktopeditors/uithemes/ravnix.json".text;
  activation = (hmOf mauve).home.activation.ravnixOnlyofficeTheme.data;

  inherit (mauve.config.ravnix.theme) roles palette font;
  allowed = pkgs.writeText "allowed.json" (
    builtins.toJSON (
      lib.attrValues palette
      ++ [
        "white"
        "0"
        "1"
        "none"
        "line"
        "light"
        # The active toolbar tab's marker.
        "2px"
        "'${font}'"
      ]
    )
  );

  # The keys of the window's Dark theme (desktop-apps
  # win-linux/res/styles/theme-dark.json, compiled into the binary, so they
  # cannot be read from the package).
  shellKeys = pkgs.writeText "shell-keys" (
    lib.concatLines [
      "border-control-focus"
      "brand-cell"
      "brand-draw"
      "brand-pdf"
      "brand-slide"
      "brand-word"
      "button-normal-opacity"
      "download-ghost-button-text"
      "download-ghost-button-text-hover"
      "download-ghost-button-text-pressed"
      "download-ghost-button-text-pressed-item-hover"
      "download-item-hover-background"
      "download-label-text"
      "download-label-text-info"
      "download-label-text-info-item-hover"
      "download-progressbar-background"
      "download-progressbar-background-item-hover"
      "download-progressbar-chunk"
      "download-scrollbar-handle"
      "download-widget-background"
      "download-widget-border"
      "logo-type"
      "menu-background"
      "menu-border"
      "menu-item-hover-background"
      "menu-separator"
      "menu-text"
      "menu-text-item-disabled"
      "menu-text-item-hover"
      "tab-active-background"
      "tab-close-hover-dark-background"
      "tab-close-hover-light-background"
      "tab-default-active-background"
      "tab-default-active-text"
      "tab-divider"
      "tab-simple-active-background"
      "tab-simple-active-text"
      "text-inverse"
      "text-normal"
      "text-pretty"
      "tool-button-active-background"
      "tool-button-background"
      "tool-button-hover-background"
      "tool-button-pressed-background"
      "tooltip-background"
      "tooltip-border"
      "tooltip-text"
      "window-background"
      "window-border"
    ]
  );
  installed = "${pkgs.onlyoffice-desktopeditors.passthru.derivation}/share/desktopeditors";
in
assert
  (officeOf withFont).drvPath != (officeOf mauve).drvPath
  || throw "ravnix.apps.onlyofficeFonts does not reach ONLYOFFICE";
assert
  (officeOf withFont).passthru.derivation.drvPath == (officeOf mauve).passthru.derivation.drvPath
  || throw "ravnix.apps.onlyofficeFonts builds the whole program again";
assert linkOf mauve == null || throw "a link to templates without ravnix.apps.onlyofficeTemplates";
assert
  lib.all refused [
    "/etc"
    "../x"
    "a/../../b"
    "a//b"
    "."
    "a/"
    "~/x"
    ""
  ]
  || throw "ravnix.apps.onlyofficeTemplates takes a folder that is not below the home directory";
pkgs.runCommand "desktop-onlyoffice-theme"
  {
    nativeBuildInputs = [
      pkgs.jq
      pkgs.ripgrep
    ];
  }
  ''
    failed=0
    fail() { printf 'FAIL: %s\n' "$*"; failed=1; }
    m=${themeOf "mauve" mauve}
    t=${themeOf "teal" teal}
    is() { # KEY, the expected value
      v=$(jq -r --arg k "$1" '.colors[$k]' "$m")
      [ "$v" = "$2" ] || fail "$1 is $v, not $2"
    }

    jq -e '.id == "ravnix" and .name == "ravnix" and .type == "dark"' "$m" >/dev/null \
      || fail "not a dark theme with id and name ravnix"
    jq -e '.colors | keys | all(test("^[A-Za-z0-9_-]+$"))' "$m" >/dev/null \
      || fail "a key ONLYOFFICE refuses: $(jq -c '.colors | keys | map(select(test("^[A-Za-z0-9_-]+$") | not))' "$m")"

    is text-normal '${roles.text}'
    is icon-normal '${roles.text}'
    is background-normal '${roles.canvas}'
    is background-toolbar '${roles.dock}'
    is toolbar-header-document '${roles.dock}'
    is highlight-button-hover '${roles.wash}'
    is highlight-button-pressed '${roles.selected}'
    is border-toolbar '${roles.line}'
    is border-control-focus '${roles.accent}'
    is highlight-text-select '${roles.accent}'
    is background-accent-button '${roles.accent}'
    is text-inverse '${roles.deepest}'
    is border-error '${palette.red}'
    is brand-word '${roles.accent}'
    # The shell's tab titles (an unreadable Crust here was a real defect):
    # the tab in front is brand-* with text-inverse, the others Text on Base.
    is tab-simple-active-text '${roles.text}'
    is tab-simple-active-background '${roles.canvas}'
    is tab-default-active-text '${roles.text}'
    is canvas-content-background white
    is border-radius-button-normal 0
    is font-family-base-custom "'${font}'"

    bad=$(jq -c --slurpfile ok ${allowed} '[.colors | to_entries[] | select(.value as $v | $ok[0] | index($v) | not)]' "$m")
    [ "$bad" = "[]" ] || fail "values that are not the theme's: $bad"

    # Teal: the accent's keys change, and nothing else.
    accentKeys=$(jq -c --arg a '${roles.accent}' '[.colors | to_entries[] | select(.value == $a) | .key]' "$m")
    jq -e --argjson ks "$accentKeys" --arg a '${palette.teal}' '[.colors[$ks[]]] | all(. == $a)' "$t" >/dev/null \
      || fail "with teal, an accent key is not teal"
    strip='del(.colors[$ks[]])'
    [ "$(jq -S --argjson ks "$accentKeys" "$strip" "$m")" = "$(jq -S --argjson ks "$accentKeys" "$strip" "$t")" ] \
      || fail "with teal, more than the accent changed"

    # Nothing is left to the stock Dark theme.
    {
      for css in ${installed}/editors/web-apps/apps/*/main/resources/css/app.css; do
        rg -o ':root \.theme-dark,:root \.theme-type-dark\{[^}]*\}' "$css" || true
        # Night, the base of the editors (packages/onlyoffice).
        rg -o ':root \.theme-night\{[^}]*\}' "$css" || true
      done
      rg -o '\.theme-dark\{[^}]*\}' ${installed}/index.html
    } | rg -o -- '--[a-z0-9-]+:(#|rgb)' | sed -e 's/^--//' -e 's/:.*//' > stock
    cat ${shellKeys} >> stock
    [ "$(sort -u stock | wc -l)" -gt 150 ] || fail "found only $(sort -u stock | wc -l) stock keys: the dark blocks were not read"
    missing=$(sort -u stock | while read -r k; do jq -e --arg k "$k" '.colors | has($k)' "$m" >/dev/null || echo "$k"; done)
    [ -z "$missing" ] || fail "colors left to the stock theme:" $missing

    target=$(readlink ${linkOf linked})
    [ "$target" = '${(hmOf linked).home.homeDirectory}/Files/My templates' ] || fail "the templates link leads to $target"

    act=${pkgs.writeText "activation" activation}
    rg -q 'bin/onlyoffice-select-theme \\$' "$act" && rg -q '^\s+"[^"]*/onlyoffice/DesktopEditors\.conf" ravnix\.json$' "$act" \
      || fail "the activation step does not select ravnix.json: $(cat "$act")"

    [ "$failed" = 0 ] && touch $out || exit 1
  ''
