# The Antigravity desktop App's stylesheet, made from ravnix.theme by
# modules/desktop/antigravity-app-theme.nix and injected into the App at build
# time (packages/antigravity-app, ravnix-theme.js). Rendered with the Mauve,
# Teal and Sky accents, the Mauve file uses only palette colors, the accent
# slots are the only ones that move, and the accent of each config is
# --primary. Every radius variable is 0, the universal rule squares the rest,
# shadows and backdrop blur are off, and nothing transitions or animates.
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
          m = builtins.match "[ \t]*(--[a-zA-Z0-9-]+):[ \t]*([^;]+);.*" line;
        in
        if m == null then
          [ ]
        else
          let
            value = builtins.match "[ \t]*([^ \t;!]+).*" (lib.elemAt m 1);
          in
          [ (lib.nameValuePair (lib.elemAt m 0) (lib.head value)) ]
      ) (lib.splitString "\n" text)
    );

  text = textOf mauve;
  s = declarations text;
  st = declarations (textOf teal);
  ss = declarations (textOf sky);

  # The slots that mark focus and place: the accent, and nothing else.
  accentSlots = [
    "--primary"
    "--color-primary"
    "--sdk-primary-color"
  ];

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
  };

  requiredRadii = [
    "--radius-xs"
    "--radius-sm"
    "--radius-md"
    "--radius-lg"
    "--radius-xl"
    "--radius-2xl"
    "--radius-3xl"
    "--card-radius"
    "--nux-composer-radius"
    "--nux-composer-frame-radius"
  ];
  radiusKeys = lib.filter (k: lib.hasInfix "radius" k) (lib.attrNames s);
  moving = lib.filter (k: !(lib.elem k accentSlots)) (lib.attrNames s);

  extra =
    lib.concatMap (
      k:
      lib.optional (
        s.${k} or null != palette.mauve
      ) "${k} is ${toString (s.${k} or null)}, not the Mauve accent"
      ++ lib.optional (
        st.${k} or null != palette.teal
      ) "${k} is ${toString (st.${k} or null)}, not the Teal accent"
      ++ lib.optional (
        ss.${k} or null != palette.sky
      ) "${k} is ${toString (ss.${k} or null)}, not the Sky accent"
    ) accentSlots
    ++ lib.concatMap (
      k:
      lib.optional (st.${k} or null != s.${k}) "${k} moves with the accent"
      ++ lib.optional (ss.${k} or null != s.${k}) "${k} moves with the accent"
    ) moving
    ++ lib.concatMap (
      k:
      lib.optional (
        s.${k} or null != fixed.${k}
      ) "${k} is ${toString (s.${k} or null)}, want ${fixed.${k}}"
    ) (lib.attrNames fixed)
    ++ lib.optional (
      s ? "--primary" && s."--primary" != palette.mauve
    ) "--primary is not the accent"
    ++ lib.optional (
      lib.any (k: s.${k} != "0") radiusKeys
    ) "a radius variable is not 0: ${toString (lib.filter (k: s.${k} != "0") radiusKeys)}"
    ++ lib.concatMap (
      k: lib.optional (!(s ? ${k})) "radius variable ${k} is missing"
    ) requiredRadii
    ++ lib.optional (
      s."--glass-shadow" or null != "none"
    ) "--glass-shadow is ${toString (s."--glass-shadow" or null)}, not none"
    ++ lib.optional (
      !(lib.hasInfix "border-radius: 0 !important;" text)
    ) "the universal border-radius rule is missing"
    ++ lib.optional (
      !(lib.hasInfix "box-shadow: none !important;" text)
    ) "the universal box-shadow rule is missing"
    ++ lib.optional (
      !(lib.hasInfix "backdrop-filter: none !important;" text)
    ) "backdrop-filter is not disabled"
    ++ lib.optional (lib.hasInfix "transition" text) "the stylesheet has a transition"
    ++ lib.optional (lib.hasInfix "animation" text) "the stylesheet has an animation";
in
colors.check "theme-antigravity-app" {
  inherit palette extra;
  mauve = textOf mauve;
  teal = textOf teal;
  sky = textOf sky;
}
