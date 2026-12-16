# The Antigravity desktop App's stylesheet, made from ravnix.theme by
# modules/desktop/antigravity-app-theme.nix and injected into the App at build
# time (packages/antigravity-app, ravnix-theme.js). Rendered with the Mauve,
# Teal and Sky accents, the stylesheet uses only palette colors, the accent
# slots are the only ones that move, and the accent of each config is
# --primary. Every radius variable is 0, the universal rule squares the rest,
# shadows and backdrop blur are off, and transitions and animations are switched off.
#
# The two fixtures hold every color and radius variable the App's own
# stylesheets define (names only). Every color name must be either set by the
# theme or in the module's explicit skip set with a one-line reason, and every
# radius name must be set to 0, so a new name in the App's stylesheets fails
# here until it has a mapping or a stated reason.
{
  self,
  inputs,
  pkgs,
  lib,
  ...
}:
let
  hm = import ../common/helpers/hm.nix { inherit self inputs pkgs lib; };
  colors = import ./helpers/colors.nix { inherit pkgs lib; };
  themeModule = ../../modules/desktop/antigravity-app-theme.nix;

  configOf = accent: (hm [
    themeModule
    { ravnix.theme.accent = lib.mkForce accent; }
  ]).config;
  mauve = configOf "mauve";
  teal = configOf "teal";
  sky = configOf "sky";
  inherit (mauve.ravnix.theme) palette roles;

  textOf = c: builtins.readFile (toString c.ravnix.antigravity.app.themeCss);

  # The `--name: value;` declarations, with `!important` dropped, as an
  # attrset.
  declarations =
    text:
    lib.listToAttrs (
      lib.concatMap (
        line:
        let
          m = builtins.match "[ \t]*(--[a-zA-Z0-9-]+):[ \t]*([^ \t;!]+).*;" line;
        in
        if m == null then
          [ ]
        else
          [ (lib.nameValuePair (lib.elemAt m 0) (lib.elemAt m 1)) ]
      ) (lib.splitString "\n" text)
    );

  fixture = path: lib.filter (n: n != "") (lib.splitString "\n" (builtins.readFile path));
  colorFixture = fixture ./helpers/antigravity-app-vars/colors.txt;
  radiusFixture = fixture ./helpers/antigravity-app-vars/radii.txt;

  text = textOf mauve;
  s = declarations text;
  st = declarations (textOf teal);
  ss = declarations (textOf sky);
  skipped = mauve.ravnix.antigravity.app.themeSkippedColors or { };

  val = set: k: if builtins.hasAttr k set then set.${k} else null;

  # Coverage of the App's own color variables: set, or skipped with a reason.
  notCovered = lib.filter (
    n: !(builtins.hasAttr n s) && !(builtins.hasAttr n skipped)
  ) colorFixture;
  bothSetAndSkipped = lib.filter (
    n: builtins.hasAttr n s && builtins.hasAttr n skipped
  ) colorFixture;
  unknownSkips = lib.filter (n: !(lib.elem n colorFixture)) (lib.attrNames skipped);
  badSkipReasons = lib.filter (
    n:
    let
      r = skipped.${n};
    in
    !builtins.isString r || r == "" || lib.hasInfix "\n" r
  ) (lib.attrNames skipped);

  # Coverage of the App's own radius variables: each is 0, and no radius key
  # in the declarations holds anything else.
  missingRadii = lib.filter (n: !(builtins.hasAttr n s)) radiusFixture;
  nonzeroRadii = lib.filter (n: builtins.hasAttr n s && s.${n} != "0") radiusFixture;
  radiusKeys = lib.filter (k: lib.hasInfix "radius" k) (lib.attrNames s);
  nonzeroRadiusKeys = lib.filter (k: s.${k} != "0") radiusKeys;

  # Every hex color in the three renders is a palette color.
  paletteHexes = lib.attrValues palette;
  stray = lib.filter (h: !(lib.elem (lib.toLower h) paletteHexes)) (
    colors.hexes (text + textOf teal + textOf sky)
  );

  # The slots that mark focus and place: the accent, and nothing else.
  accentSlots = [
    "--primary"
    "--color-primary"
    "--sdk-primary-color"
    "--sdk-primary"
    "--sdk-primary-hover"
    "--sdk-primary-active"
    "--cta"
    "--link"
    "--sdk-text-info"
    "--session-speaker-accent"
    "--focus-ring-color"
    "--nux-focus-ring"
    "--sdk-search-focus-border"
    "--sdk-scrollbar-indicator-color"
    "--sdk-scrollbar-indicator-hover-color"
  ];
  accents = [
    {
      name = "Mauve";
      set = s;
      color = palette.mauve;
    }
    {
      name = "Teal";
      set = st;
      color = palette.teal;
    }
    {
      name = "Sky";
      set = ss;
      color = palette.sky;
    }
  ];
  accentFailures = lib.concatMap (
    k:
    lib.optional (!(builtins.hasAttr k s)) "accent slot ${k} is missing"
    ++ lib.concatMap (
      a:
      lib.optional (
        val a.set k != a.color
      ) "${k} is ${toString (val a.set k)}, not the ${a.name} accent"
    ) accents
  ) accentSlots;

  nonAccent = lib.filter (k: !(lib.elem k accentSlots)) (lib.attrNames s);
  keysEqual =
    lib.attrNames s == lib.attrNames st && lib.attrNames s == lib.attrNames ss;
  moving = lib.concatMap (
    k:
    lib.optional (val st k != val s k) "${k} moves with the accent"
    ++ lib.optional (val ss k != val s k) "${k} moves with the accent"
  ) nonAccent;

  # The mapping of the variables the first round already set, plus a
  # representative of each group the fix list maps.
  fixed = {
    "--background" = roles.canvas;
    "--color-background" = roles.canvas;
    "--foreground" = roles.text;
    "--color-foreground" = roles.text;
    "--primary-foreground" = roles.deepest;
    "--color-primary-foreground" = roles.deepest;
    "--secondary" = roles.selected;
    "--color-secondary" = roles.selected;
    "--muted" = roles.wash;
    "--color-muted" = roles.wash;
    "--muted-foreground" = roles.secondary;
    "--color-muted-foreground" = roles.secondary;
    "--card" = roles.wash;
    "--color-card" = roles.wash;
    "--border" = roles.line;
    "--color-border" = roles.line;
    "--sidebar" = roles.dock;
    "--color-sidebar" = roles.dock;
    "--color-error" = palette.red;
    "--color-warning" = palette.peach;
    "--color-success" = palette.green;
    "--sdk-background-primary" = roles.canvas;
    "--sdk-text-primary" = roles.text;
    "--sdk-color-text-base" = roles.text;
    "--sdk-color-text-muted" = roles.secondary;
    "--sdk-border-color" = roles.line;
    "--sdk-color-border-base" = roles.line;
    "--sdk-secondary-color" = roles.selected;

    # Backgrounds, strips, surfaces and borders.
    "--shell" = roles.canvas;
    "--shell-canvas" = roles.canvas;
    "--sdk-background-viewport" = roles.canvas;
    "--sdk-color-canvas" = roles.canvas;
    "--sdk-color-black" = roles.canvas;
    "--sidebar-muted" = roles.dock;
    "--sidebar-secondary" = roles.dock;
    "--sdk-sidebar-bg" = roles.dock;
    "--sdk-toolbar-bg" = roles.dock;
    "--sdk-background-base" = roles.dock;
    "--sdk-background-secondary" = roles.dock;
    "--sdk-color-surface-alt" = roles.dock;
    "--card-border" = roles.line;
    "--card-edge" = roles.line;
    "--glass-border" = roles.line;
    "--sdk-color-border-dark" = roles.line;
    "--sdk-thumbnail-border-hover" = roles.line;
    "--glass" = roles.wash;
    "--sdk-color-surface" = roles.wash;
    "--sdk-input-bg" = roles.wash;
    "--sdk-search-bg" = roles.wash;
    "--sdk-comment-card-bg" = roles.wash;
    "--sdk-nav-button-hover-bg" = roles.wash;
    "--sdk-nav-button-active-bg" = roles.selected;
    "--sdk-action-button-hover-bg" = roles.wash;
    "--sdk-action-button-active-bg" = roles.selected;

    # Text on the accent, muted text and state hues. The active action button
    # has a selected (Surface1) background, so its text is Text, not Crust
    # (Crust is for text on an accent fill, docs/style.md).
    "--cta-foreground" = roles.deepest;
    "--sdk-action-button-active-color" = roles.text;
    "--placeholder" = roles.placeholder;
    "--sdk-input-placeholder" = roles.placeholder;
    "--sdk-search-placeholder" = roles.placeholder;
    "--sdk-text-disabled" = roles.secondary;
    "--sdk-comment-timestamp-color" = roles.secondary;
    "--sdk-comment-content-color" = roles.text;
    "--error" = palette.red;
    "--warning" = palette.peach;
    "--success" = palette.green;
    "--sdk-text-error" = palette.red;
    "--sdk-text-success" = palette.green;
    "--sdk-text-warning" = palette.peach;
    "--sdk-color-error" = palette.red;
    "--color-window-close" = palette.red;
    "--color-gold" = palette.yellow;
    "--color-gold-500" = palette.yellow;
    "--color-orange" = palette.peach;
    "--color-orange-500" = palette.peach;
    "--color-green" = palette.green;
    "--color-green-500" = palette.green;

    # Tailwind scales and neutrals.
    "--color-red-50" = palette.red;
    "--color-red-500" = palette.red;
    "--color-amber-500" = palette.yellow;
    "--color-yellow-400" = palette.yellow;
    "--color-emerald-500" = palette.green;
    "--color-teal-500" = palette.teal;
    "--color-cyan-500" = palette.sky;
    "--color-sky-500" = palette.sky;
    "--color-blue-500" = palette.blue;
    "--color-indigo-500" = palette.lavender;
    "--color-violet-500" = palette.mauve;
    "--color-purple-500" = palette.mauve;
    "--color-pink-500" = palette.pink;
    "--color-rose-500" = palette.pink;
    "--color-gray-300" = palette.overlay2;
    "--color-gray-400" = palette.overlay1;
    "--color-gray-500" = palette.overlay0;
    "--color-gray-700" = palette.surface1;
    "--color-gray-800" = palette.surface0;
    "--color-zinc-300" = palette.overlay2;
    "--color-zinc-700" = palette.surface1;
    "--color-neutral-500" = palette.overlay0;
    "--color-slate-500" = palette.overlay0;
    "--color-surface-500" = palette.surface1;
    "--color-overlay-default" = palette.overlay1;
    "--color-black" = palette.crust;
    "--color-white" = roles.text;

    # Code colors and charts.
    "--code-foreground" = roles.text;
    "--syntax-keyword" = palette.mauve;
    "--syntax-string" = palette.green;
    "--syntax-number" = palette.peach;
    "--syntax-constant" = palette.peach;
    "--syntax-function" = palette.blue;
    "--syntax-class-name" = palette.yellow;
    "--syntax-tag" = palette.red;
    "--syntax-deleted" = palette.red;
    "--syntax-inserted" = palette.green;
    "--syntax-operator" = palette.sky;
    "--syntax-comment" = roles.muted;
    "--syntax-punctuation" = palette.overlay2;
    "--syntax-property" = palette.lavender;
    "--syntax-attr-name" = palette.blue;
    "--syntax-attr-value" = palette.green;
    "--syntax-builtin" = palette.red;
    "--syntax-regex" = palette.green;
    "--syntax-variable" = roles.text;
    "--syntax-default-fg" = roles.text;
    # Charts take the diagram hues (docs/style.md), never Red or Yellow.
    "--chart-1" = palette.sky;
    "--chart-2" = palette.teal;
    "--chart-3" = palette.lavender;
    "--chart-4" = palette.pink;
    "--chart-5" = palette.sapphire;
    "--chart-6" = palette.flamingo;
  };
  fixedFailures = lib.concatMap (
    k:
    lib.optional (
      val s k != fixed.${k}
    ) "${k} is ${toString (val s k)}, want ${fixed.${k}}"
    ++ lib.optional (val st k != fixed.${k}) "${k} moves with the accent"
  ) (lib.attrNames fixed);

  # Shadows: every shadow variable is none, and the global rule stays.
  requiredShadows = [
    "--glass-shadow"
    "--sdk-shadow-xs"
    "--sdk-shadow-sm"
    "--sdk-shadow-md"
    "--sdk-shadow-lg"
    "--sdk-shadow-xl"
    "--shadow-sm"
    "--shadow-md"
    "--shadow-lg"
    "--drop-shadow-sm"
    "--drop-shadow-md"
    "--sdk-sidebar-shadow"
    "--sdk-toolbar-shadow"
    "--nux-chip-shadow"
    "--peek-shadow"
    "--image-gen-pill-shadow"
  ];
  missingShadows = lib.filter (k: !(builtins.hasAttr k s)) requiredShadows;
  shadowKeys = lib.filter (k: lib.hasInfix "shadow" k) (lib.attrNames s);
  badShadows = lib.filter (k: s.${k} != "none") shadowKeys;
  thumbnailShadow = lib.any (k: lib.hasPrefix "--sdk-thumbnail-shadow" k) (lib.attrNames s);

  extra =
    lib.optional (notCovered != [ ]) "color variables with no mapping or skip: ${lib.concatStringsSep ", " notCovered}"
    ++ lib.optional (bothSetAndSkipped != [ ]) "color variables both mapped and skipped: ${lib.concatStringsSep ", " bothSetAndSkipped}"
    ++ lib.optional (unknownSkips != [ ]) "skipped names that are not in the color fixture: ${lib.concatStringsSep ", " unknownSkips}"
    ++ lib.optional (badSkipReasons != [ ]) "skipped names without a one-line reason: ${lib.concatStringsSep ", " badSkipReasons}"
    ++ lib.optional (missingRadii != [ ]) "radius variables missing: ${lib.concatStringsSep ", " missingRadii}"
    ++ lib.optional (nonzeroRadii != [ ]) "radius variables not 0: ${lib.concatStringsSep ", " nonzeroRadii}"
    ++ lib.optional (nonzeroRadiusKeys != [ ]) "radius keys not 0: ${lib.concatStringsSep ", " nonzeroRadiusKeys}"
    ++ lib.optional (stray != [ ]) "colors that are not the palette's: ${lib.concatStringsSep ", " (lib.unique stray)}"
    ++ accentFailures
    ++ lib.optional (!keysEqual) "the declarations change between the accent renders"
    ++ moving
    ++ fixedFailures
    ++ lib.optional (missingShadows != [ ]) "shadow variables missing: ${lib.concatStringsSep ", " missingShadows}"
    ++ lib.optional (badShadows != [ ]) "shadow variables not none: ${lib.concatStringsSep ", " badShadows}"
    ++ lib.optional (!thumbnailShadow) "no --sdk-thumbnail-shadow* variable is set to none"
    ++ lib.optional (
      !(lib.hasInfix "border-radius: 0 !important;" text)
    ) "the universal border-radius rule is missing"
    ++ lib.optional (
      !(lib.hasInfix "box-shadow: none !important;" text)
    ) "the universal box-shadow rule is missing"
    ++ lib.optional (
      !(lib.hasInfix "backdrop-filter: none !important;" text)
    ) "backdrop-filter is not disabled"
    # The App re-declares its variables below :root (tw.css `.dark, …,
    # [data-theme='dark']`, jetbox.css `@scope … :scope[data-theme="dark"]`,
    # `.theme-dark`, `.agy-inset-shell`, the session tones) and its theme
    # picker may set them inline; a :root-only block loses on those elements.
    ++ map (s: "the variable block does not reach ${s}") (
      lib.filter (s: !(lib.hasInfix s text)) [
        ".dark,"
        ".dark-theme,"
        "[data-theme],"
        "[data-agy-theme],"
        ".theme-dark,"
        ".theme-light,"
        ".agy-inset-shell,"
        "[class*=\"agy-session-tone-\"],"
        "[style*=\"--\"]"
      ]
    )
    # The App's seasonal decoration (a WebGL frost overlay and a snow ridge on
    # the composer, data-testid holiday-*) is animated and translucent.
    ++ lib.optional (
      !(lib.hasInfix "[data-testid^=\"holiday-\"] {\n  display: none !important;" text)
    ) "the holiday overlays are not hidden"
    # Motion is switched off (docs/style.md rule 5; tools/check-style allows
    # these keys at none), and nothing in the stylesheet switches it on.
    ++ lib.optional (
      !(lib.hasInfix "transition: none !important;" text)
    ) "the universal rule does not switch transitions off"
    ++ lib.optional (
      !(lib.hasInfix "animation: none !important;" text)
    ) "the universal rule does not switch animations off"
    ++ lib.optional (
      builtins.match ".*(transition|animation)[a-z-]*: *[^n ][^;]*;.*" (lib.replaceStrings [ "\n" ] [ " " ] text) != null
    ) "the stylesheet switches motion on somewhere";
in
pkgs.runCommand "theme-antigravity-app" { } (
  if extra == [ ] then
    ''
      touch $out
    ''
  else
    ''
      printf '%s\n' ${lib.escapeShellArgs extra} >&2
      exit 1
    ''
)
