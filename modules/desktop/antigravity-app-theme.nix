# The Antigravity App's stylesheet, made from ravnix.theme. The App is an
# Electron shell around a UI its language server serves from
# http://127.0.0.1:<port>; it has no theme file of its own that carries
# ravnix's colors and square corners, so packages/antigravity-app injects this
# CSS into every window of that origin at build time (ravnix-theme.js). The
# App's ~/.gemini/config/config.json is never written.
#
# The variables are the shadcn-style, SDK and Tailwind ones of the App's
# stylesheets (/jetbox.css and /compiled_tailwind.css); tests/theme/helpers/
# antigravity-app-vars holds every color and radius name they define. How
# they map (docs/style.md):
#   - Base is the background, Mantle the strips and sidebars (dock), Surface0
#     the cards, inputs, glass, popovers and washes, Surface1 the selected
#     and active surfaces, Text the foreground, Subtext0 the muted text,
#     Surface2 every border (roles.line);
#   - the accent marks focus and place: primary, CTA, link, info, focus
#     rings, the speaker accent, scrollbar indicators and the SDK primary
#     (hover and active too, flat, no shimmer); the text on the accent is
#     Crust (roles.deepest);
#   - state keeps its hue whatever the accent is: Red error, Peach warning,
#     Green success; the Tailwind hue scales and the syntax colors are the
#     Catppuccin hues from the palette (keyword Mauve, string Green, number
#     and constant Peach, function Blue, class Yellow, tag and deleted Red,
#     inserted Green, operator Sky, punctuation and comment overlays); charts
#     take the diagram hues (Sky, Teal, Lavender, Pink, Sapphire, Flamingo),
#     never Red or Yellow;
#   - translucent overlays, editor highlights with alpha, illustrations and
#     the App's other alpha-only variables are skipped, each with its reason
#     (the skip set below; the palette has no translucent color);
#   - square corners: every radius variable is 0, and the universal rule
#     squares anything that still sets a literal radius (the 9999px pills);
#   - flat, opaque and still: every shadow variable is none, no backdrop
#     blur, and the universal rule switches CSS transitions and animations
#     off (docs/style.md rule 5).
{
  config,
  lib,
  pkgs,
  ...
}:
let
  inherit (config.ravnix.theme) palette roles;

  accent = roles.accent;

  coreColors = {
    "--background" = roles.canvas;
    "--border" = roles.line;
    "--card" = roles.wash;
    "--card-border" = roles.line;
    "--card-edge" = roles.line;
    "--cta" = accent;
    "--cta-foreground" = roles.deepest;
    "--error" = palette.red;
    "--focus-ring-color" = accent;
    "--focus-ring-offset-color" = roles.canvas;
    "--foreground" = roles.text;
    "--glass" = roles.wash;
    "--glass-border" = roles.line;
    "--link" = accent;
    "--muted" = roles.wash;
    "--muted-foreground" = roles.secondary;
    "--nux-focus-ring" = accent;
    "--placeholder" = roles.placeholder;
    "--primary" = accent;
    "--primary-foreground" = roles.deepest;
    "--secondary" = roles.selected;
    "--secondary-foreground" = roles.text;
    "--session-speaker-accent" = accent;
    "--shell" = roles.canvas;
    "--shell-canvas" = roles.canvas;
    "--sidebar" = roles.dock;
    "--sidebar-muted" = roles.dock;
    "--sidebar-secondary" = roles.dock;
    "--success" = palette.green;
    "--warning" = palette.peach;

    # The shadcn-style --color-* copies the first round set, kept alongside
    # their --name variables.
    "--color-background" = roles.canvas;
    "--color-foreground" = roles.text;
    "--color-primary" = accent;
    "--color-primary-foreground" = roles.deepest;
    "--color-secondary" = roles.selected;
    "--color-muted" = roles.wash;
    "--color-muted-foreground" = roles.secondary;
    "--color-card" = roles.wash;
    "--color-border" = roles.line;
    "--color-sidebar" = roles.dock;
    "--color-error" = palette.red;
    "--color-warning" = palette.peach;
    "--color-success" = palette.green;

    # Single named colors outside the numeric scales.
    "--color-black" = palette.crust;
    "--color-white" = roles.text;
    "--color-overlay-default" = palette.overlay1;
    "--color-surface-500" = palette.surface1;
    "--color-window-close" = palette.red;
    "--color-gold" = palette.yellow;
    "--color-gold-500" = palette.yellow;
    "--color-orange" = palette.peach;
    "--color-green" = palette.green;
  };

  sdkColors = {
    "--sdk-action-button-active-bg" = roles.selected;
    # Text on the selected (Surface1) background; Crust is for text on an
    # accent fill (docs/style.md).
    "--sdk-action-button-active-color" = roles.text;
    "--sdk-action-button-hover-bg" = roles.wash;
    "--sdk-background-base" = roles.dock;
    "--sdk-background-primary" = roles.canvas;
    "--sdk-background-secondary" = roles.dock;
    "--sdk-background-tertiary" = roles.wash;
    "--sdk-background-viewport" = roles.canvas;
    "--sdk-border-color" = roles.line;
    "--sdk-button-hover-bg" = roles.wash;
    "--sdk-color-black" = roles.canvas;
    "--sdk-color-border-base" = roles.line;
    "--sdk-color-border-dark" = roles.line;
    "--sdk-color-border-hover" = roles.line;
    "--sdk-color-border-light" = roles.line;
    "--sdk-color-canvas" = roles.canvas;
    "--sdk-color-error" = palette.red;
    "--sdk-color-surface" = roles.wash;
    "--sdk-color-surface-alt" = roles.dock;
    "--sdk-color-text-base" = roles.text;
    "--sdk-color-text-muted" = roles.secondary;
    "--sdk-color-white" = roles.text;
    "--sdk-comment-avatar-bg" = roles.selected;
    "--sdk-comment-badge-bg" = roles.selected;
    "--sdk-comment-card-bg" = roles.wash;
    "--sdk-comment-content-color" = roles.text;
    "--sdk-comment-timestamp-color" = roles.secondary;
    "--sdk-input-bg" = roles.wash;
    "--sdk-input-placeholder" = roles.placeholder;
    "--sdk-nav-button-active-bg" = roles.selected;
    "--sdk-nav-button-hover-bg" = roles.wash;
    "--sdk-nav-input-bg" = roles.wash;
    "--sdk-primary" = accent;
    "--sdk-primary-active" = accent;
    "--sdk-primary-color" = accent;
    "--sdk-primary-hover" = accent;
    "--sdk-scrollbar-btn-active-bg" = roles.selected;
    "--sdk-scrollbar-btn-hover-bg" = roles.wash;
    "--sdk-scrollbar-indicator-color" = accent;
    "--sdk-scrollbar-indicator-hover-color" = accent;
    "--sdk-scrollbar-popover-bg" = roles.wash;
    "--sdk-scrollbar-popover-item-hover" = roles.selected;
    "--sdk-scrollbar-thumb-active" = roles.placeholder;
    "--sdk-scrollbar-thumb-bg" = roles.line;
    "--sdk-scrollbar-thumb-hover" = roles.muted;
    "--sdk-scrollbar-track-bg" = roles.canvas;
    "--sdk-search-bg" = roles.wash;
    "--sdk-search-focus-bg" = roles.selected;
    "--sdk-search-focus-border" = accent;
    "--sdk-search-icon-color" = roles.secondary;
    "--sdk-search-placeholder" = roles.placeholder;
    "--sdk-secondary-active" = roles.selected;
    "--sdk-secondary-color" = roles.selected;
    "--sdk-secondary-hover" = roles.selected;
    "--sdk-sidebar-bg" = roles.dock;
    "--sdk-text-disabled" = roles.secondary;
    "--sdk-text-error" = palette.red;
    "--sdk-text-info" = accent;
    "--sdk-text-muted" = roles.secondary;
    "--sdk-text-primary" = roles.text;
    "--sdk-text-success" = palette.green;
    "--sdk-text-warning" = palette.peach;
    "--sdk-thumbnail-bg" = roles.wash;
    "--sdk-thumbnail-bg-active" = roles.selected;
    "--sdk-thumbnail-border-hover" = roles.line;
    "--sdk-thumbnail-image-bg" = roles.wash;
    "--sdk-thumbnail-number-active-color" = roles.text;
    "--sdk-toolbar-bg" = roles.dock;
  };

  # Catppuccin's own code colors. Keyword, string, number, constant, function,
  # class name, tag, deleted/inserted, operator, overlays, property and
  # attribute names, variable and default text; regex reads as a string and a
  # builtin as red.
  syntaxColors = {
    "--code-foreground" = roles.text;
    "--syntax-attr-name" = palette.blue;
    "--syntax-attr-value" = palette.green;
    "--syntax-builtin" = palette.red;
    "--syntax-class-name" = palette.yellow;
    "--syntax-comment" = roles.muted;
    "--syntax-constant" = palette.peach;
    "--syntax-default-fg" = roles.text;
    "--syntax-deleted" = palette.red;
    "--syntax-function" = palette.blue;
    "--syntax-inserted" = palette.green;
    "--syntax-keyword" = palette.mauve;
    "--syntax-number" = palette.peach;
    "--syntax-operator" = palette.sky;
    "--syntax-property" = palette.lavender;
    "--syntax-punctuation" = palette.overlay2;
    "--syntax-regex" = palette.green;
    "--syntax-string" = palette.green;
    "--syntax-tag" = palette.red;
    "--syntax-variable" = roles.text;
  };

  # The diagram hues (docs/style.md), never Red or Yellow and not the accent:
  # chart data is not focus or place.
  chartColors = {
    "--chart-1" = palette.sky;
    "--chart-2" = palette.teal;
    "--chart-3" = palette.lavender;
    "--chart-4" = palette.pink;
    "--chart-5" = palette.sapphire;
    "--chart-6" = palette.flamingo;
  };

  # The Tailwind hue scales: every step of a hue is the one Catppuccin hue.
  tailwindHues = {
    red = {
      color = palette.red;
      steps = [
        "50"
        "100"
        "200"
        "300"
        "400"
        "500"
        "600"
        "900"
        "950"
      ];
    };
    orange = {
      color = palette.peach;
      steps = [
        "500"
        "600"
      ];
    };
    amber = {
      color = palette.yellow;
      steps = [
        "300"
        "400"
        "500"
        "600"
        "700"
        "900"
        "950"
      ];
    };
    yellow = {
      color = palette.yellow;
      steps = [
        "200"
        "400"
        "500"
        "600"
        "800"
      ];
    };
    green = {
      color = palette.green;
      steps = [
        "300"
        "400"
        "500"
        "600"
      ];
    };
    emerald = {
      color = palette.green;
      steps = [
        "400"
        "500"
        "600"
      ];
    };
    teal = {
      color = palette.teal;
      steps = [
        "400"
        "500"
        "600"
        "700"
      ];
    };
    cyan = {
      color = palette.sky;
      steps = [
        "400"
        "500"
        "600"
      ];
    };
    sky = {
      color = palette.sky;
      steps = [ "500" ];
    };
    blue = {
      color = palette.blue;
      steps = [
        "300"
        "400"
        "500"
        "600"
      ];
    };
    indigo = {
      color = palette.lavender;
      steps = [
        "400"
        "500"
        "600"
      ];
    };
    violet = {
      color = palette.mauve;
      steps = [
        "500"
        "600"
      ];
    };
    purple = {
      color = palette.mauve;
      steps = [
        "300"
        "400"
        "500"
        "600"
      ];
    };
    pink = {
      color = palette.pink;
      steps = [
        "400"
        "500"
      ];
    };
    rose = {
      color = palette.pink;
      steps = [
        "400"
        "500"
      ];
    };
  };
  hueColors = lib.listToAttrs (
    lib.concatMap (
      hue:
      let
        inherit (tailwindHues.${hue}) color steps;
      in
      map (step: lib.nameValuePair "--color-${hue}-${step}" color) steps
    ) (lib.attrNames tailwindHues)
  );

  # The gray scales by lightness: 300/400 lighter overlays, 500 middle
  # overlay, 700/800 surfaces; Surface500 is the middle surface.
  neutralSteps = {
    "300" = palette.overlay2;
    "400" = palette.overlay1;
    "500" = palette.overlay0;
    "700" = palette.surface1;
    "800" = palette.surface0;
  };
  neutralFamilies = {
    gray = [
      "300"
      "400"
      "500"
      "700"
      "800"
    ];
    zinc = [
      "300"
      "400"
      "500"
      "700"
    ];
    neutral = [
      "400"
      "500"
    ];
    slate = [
      "400"
      "500"
    ];
  };
  neutralColors = lib.listToAttrs (
    lib.concatMap (
      family:
      map (
        step: lib.nameValuePair "--color-${family}-${step}" neutralSteps.${step}
      ) neutralFamilies.${family}
    ) (lib.attrNames neutralFamilies)
  );

  colors = coreColors // sdkColors // syntaxColors // chartColors // hueColors // neutralColors;

  # The variables left alone, grouped by why. Every one is in the color
  # fixture in tests/theme/helpers/antigravity-app-vars/colors.txt, and a
  # fixture name is either here or in `colors`.
  skipGroups = [
    {
      reason = "translucent overlay, selection, cursor, sash, focus or scrim by design";
      names = [
        "--bg-cursor-line"
        "--bg-selection"
        "--bg-selection-overlay"
        "--fg-cursor"
        "--sash-glow"
        "--sash-line"
        "--scrim"
        "--sdk-comment-highlight-bg"
        "--sdk-primary-light"
        "--sdk-search-focus-ring"
        "--sdk-text-select"
      ];
    }
    {
      reason = "editor find-match highlights carry alpha";
      names = [
        "--vscode-editor-findMatchBackground"
        "--vscode-editor-findMatchHighlightBackground"
      ];
    }
    {
      reason = "generated-image illustration colors";
      names = [
        "--image-gen-banana"
        "--image-gen-banana-cheek"
        "--image-gen-banana-core"
        "--image-gen-banana-eye-hi"
        "--image-gen-banana-face"
        "--image-gen-banana-fill"
        "--image-gen-banana-spark"
        "--image-gen-banana-spark-mini"
        "--image-gen-banana-stem"
        "--image-gen-banana-text"
        "--image-gen-champagne"
        "--image-gen-champagne-soft"
        "--image-gen-pill-bg"
        "--image-gen-pill-border"
      ];
    }
    {
      reason = "vault illustration colors";
      names = [
        "--vault-art"
        "--vault-back"
        "--vault-bolt"
        "--vault-coin-reed"
        "--vault-coin-rim"
        "--vault-coin-side"
        "--vault-depth"
        "--vault-door"
        "--vault-door-edge"
        "--vault-edge"
        "--vault-hinge"
        "--vault-hinge-edge"
        "--vault-inside"
        "--vault-inside-deep"
        "--vault-metal"
        "--vault-plate-edge"
        "--vault-tick"
      ];
    }
  ];
  skip = lib.listToAttrs (
    lib.concatMap (group: map (name: lib.nameValuePair name group.reason) group.names) skipGroups
  );

  # Every radius variable the App's stylesheets define is 0; the families the
  # recon saw only as patterns keep their common names too, and the universal
  # rule below squares anything that still sets a literal radius.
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
    "--nux-radius-pill"
    "--sdk-action-button-border-radius"
    "--sdk-border-radius-xs"
    "--sdk-border-radius-sm"
    "--sdk-border-radius-md"
    "--sdk-border-radius-lg"
    "--sdk-border-radius-xl"
    "--sdk-border-radius-2xl"
    "--sdk-border-radius-3xl"
    "--sdk-border-radius-full"
    "--sdk-border-radius-none"
    "--sdk-comment-border-radius"
    "--sdk-nav-button-border-radius"
    "--sdk-scrollbar-border-radius"
    "--sdk-scrollbar-indicator-border-radius"
    "--sdk-scrollbar-thumb-border-radius"
    "--sdk-sidebar-border-radius"
    "--sdk-toolbar-border-radius"
  ];

  # Every shadow variable is none; the universal box-shadow rule stays.
  shadows = [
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
    "--sdk-thumbnail-shadow"
    "--sdk-thumbnail-shadow-xs"
    "--sdk-thumbnail-shadow-sm"
    "--sdk-thumbnail-shadow-md"
    "--sdk-thumbnail-shadow-lg"
    "--sdk-thumbnail-shadow-xl"
    "--sdk-thumbnail-shadow-2xl"
    "--sdk-thumbnail-shadow-default"
    "--sdk-thumbnail-shadow-hover"
    "--sdk-thumbnail-shadow-active"
    "--nux-chip-shadow"
    "--peek-shadow"
    "--image-gen-pill-shadow"
  ];

  colorLines = lib.concatStrings (
    lib.mapAttrsToList (name: value: "  ${name}: ${value} !important;\n") colors
  );
  radiusLines = lib.concatMapStrings (name: "  ${name}: 0 !important;\n") radii;
  shadowLines = lib.concatMapStrings (name: "  ${name}: none !important;\n") shadows;

  css = ''
    /*
     * ravnix: the Antigravity App in ravnix.theme. Generated at build time by
     * modules/desktop/antigravity-app-theme.nix; every declaration is
     * !important so it wins over the App's own stylesheets. The variables
     * go on every element the App re-declares them on, not on :root alone:
     * its own theme classes and attributes, and elements with inline
     * variables from its theme picker.
     */
    :root,
    .dark,
    .dark-theme,
    .vscode-dark,
    .vscode-light,
    [data-theme],
    [data-agy-theme],
    .theme-dark,
    .theme-light,
    .agy-inset-shell,
    [class*="agy-session-tone-"],
    [style*="--"] {
    ${colorLines}${radiusLines}${shadowLines}    }

    *, *::before, *::after {
      border-radius: 0 !important;
      box-shadow: none !important;
      backdrop-filter: none !important;
      -webkit-backdrop-filter: none !important;
      transition: none !important;
      animation: none !important;
    }

    /* The App's seasonal decoration: a WebGL frost overlay and a snow ridge
     * on the composer, animated and translucent. */
    [data-testid^="holiday-"] {
      display: none !important;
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
  options.ravnix.antigravity.app.themeSkippedColors = lib.mkOption {
    type = lib.types.attrsOf lib.types.str;
    readOnly = true;
    internal = true;
    description = "Color variables the App's stylesheets define that ravnix leaves alone, each with its one-line reason.";
  };

  config.ravnix.antigravity.app.themeCss = pkgs.writeText "ravnix-theme.css" css;
  config.ravnix.antigravity.app.themeSkippedColors = skip;
}
