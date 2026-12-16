# The Antigravity App's stylesheet, made from ravnix.theme. The App is an
# Electron shell around a UI its language server serves from
# http://127.0.0.1:<port>; it has no theme file of its own that carries
# ravnix's colors and square corners, so packages/antigravity-app injects this
# CSS into every window of that origin at build time (ravnix-theme.js). The
# App's ~/.gemini/config/config.json is never written.
#
# The variables are the shadcn-style and SDK ones of the App's stylesheets
# (/jetbox.css and /compiled_tailwind.css). How they map (docs/style.md):
#   - Base is the background, Mantle the sidebar, Surface0 the cards and muted
#     surfaces, Surface1 the secondary surface, Text the foreground, Subtext0
#     the muted text, Surface2 the border;
#   - the accent marks focus and place: --primary, its --color-* copy and the
#     SDK's primary color; the text on it is Crust;
#   - state keeps its hue whatever the accent is: Red error, Peach warning,
#     Green success;
#   - square corners: every radius variable is 0, and the universal rule
#     squares anything that still sets a literal radius (the 9999px pills);
#   - flat and opaque: no shadow, no backdrop blur, no transition, no
#     animation.
{
  config,
  lib,
  pkgs,
  ...
}:
let
  inherit (config.ravnix.theme) palette roles;

  accent = roles.accent;

  # Every color variable the App's stylesheets define, set to its role.
  colors = {
    "--background" = roles.canvas;
    "--color-background" = roles.canvas;
    "--foreground" = roles.text;
    "--color-foreground" = roles.text;
    "--primary" = accent;
    "--color-primary" = accent;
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
    "--sdk-primary-color" = accent;
    "--sdk-secondary-color" = roles.selected;
  };

  # Every radius variable the App's stylesheets name is 0. The families the
  # recon saw only as patterns (--nux-radius-*, --sdk-border-radius-*,
  # --sdk-*-border-radius) are squared by the universal rule below as well;
  # their common names are written out here so a var() use sees 0 too.
  radii = [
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
    "--nux-radius-xs"
    "--nux-radius-sm"
    "--nux-radius-md"
    "--nux-radius-lg"
    "--nux-radius-xl"
    "--nux-radius-2xl"
    "--nux-radius-3xl"
    "--sdk-border-radius-xs"
    "--sdk-border-radius-sm"
    "--sdk-border-radius-md"
    "--sdk-border-radius-lg"
    "--sdk-border-radius-xl"
    "--sdk-border-radius-2xl"
    "--sdk-border-radius-3xl"
  ];

  colorLines = lib.concatStrings (
    lib.mapAttrsToList (name: value: "  ${name}: ${value} !important;\n") colors
  );
  radiusLines = lib.concatMapStrings (name: "  ${name}: 0 !important;\n") radii;

  css = ''
    /*
     * ravnix: the Antigravity App in ravnix.theme. Generated at build time by
     * modules/desktop/antigravity-app-theme.nix; every declaration is
     * !important so it wins over the App's own stylesheets.
     */
    :root {
    ${colorLines}${radiusLines}  --glass-shadow: none !important;
    }

    *, *::before, *::after {
      border-radius: 0 !important;
      box-shadow: none !important;
      backdrop-filter: none !important;
      -webkit-backdrop-filter: none !important;
    }
  '';
in
{
  options.ravnix.antigravity.app.themeCss = lib.mkOption {
    type = lib.types.either lib.types.path lib.types.package;
    readOnly = true;
    internal = true;
    description = "The Antigravity App's stylesheet, generated from ravnix.theme and passed to packages/antigravity-app.";
  };

  config.ravnix.antigravity.app.themeCss = pkgs.writeText "ravnix-theme.css" css;
}
