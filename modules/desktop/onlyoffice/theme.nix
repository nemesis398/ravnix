# The ravnix interface theme of ONLYOFFICE Desktop Editors, as the attribute
# set that ./default.nix writes out as JSON into
# ~/.local/share/onlyoffice/desktopeditors/uithemes/ravnix.json.
#
# Where ONLYOFFICE reads it (9.4.0, desktop-apps win-linux/src/cthemes.cpp):
# at start it adds every *.json of that directory as a theme. The id and every
# key of `colors` must match [\w-], and a key left out is the built-in Dark
# theme's. The same `colors` reach three readers:
#
#   - the window around the editors (Qt: tab bar, menus, tooltips, the
#     download popup), whose 49 keys are desktop-apps
#     win-linux/res/styles/theme-dark.json;
#   - the start page (index.html), which writes them out as CSS variables;
#   - the editors (web-apps), which write every key out as `--key:value`
#     under `:root .ravnix` and check neither name nor value. So this file
#     sets more than colors: the radius variables, the font, the shadows and
#     the icon opacities are CSS variables of the editors too.
#
# Every color is a role or a state hue of the theme module (docs/style.md):
# Mantle for the strips that frame the work (the header, the toolbar, the
# panes, the status bar), Base for the canvas, the Surface0 wash for hover,
# Surface1 for pressed and selected, Surface2 for lines, the accent for focus
# and place (focus frames, the active tab's marker, the selection, links, the
# primary button), Crust on an accent fill. The document page stays white: it
# is the document, not the interface. The four document kinds keep a hue of
# their own, as ONLYOFFICE gives them one: Word Blue, Spreadsheet Green,
# Presentation Peach, PDF Red, Diagram Teal.
#
# What stays an alpha (listed as an exception in ../apps.nix): the opacity of
# a disabled control (component-disabled-opacity, disabled-element-opacity)
# and the mask behind a modal dialog (modal-window-mask-opacity), which would
# hide the document if it were opaque.
{
  palette,
  roles,
  font,
}:
let
  # One value for a list of keys.
  all = value: keys: builtins.listToAttrs (map (name: { inherit name value; }) keys);

  # The editors name some keys once per document kind.
  kinds = [
    "document"
    "spreadsheet"
    "presentation"
    "pdf"
    "visio"
  ];
  perKind = prefix: map (k: "${prefix}-${k}") kinds;

  quotedFont = "'${font}'";
in
{
  id = "ravnix";
  name = "ravnix";
  type = "dark";
  colors =
    # The strips that frame the work: Mantle.
    all roles.dock (
      perKind "toolbar-header"
      ++ perKind "text-toolbar-header-on-background"
      ++ [
        "background-toolbar"
        "background-toolbar-additional"
        "background-toolbar-tab"
        "background-pane"
        "background-pane-additional"
        "background-statusbar"
        "background-tabbar"
        "border-sidebar"
        "border-tabbar"
        "border-toolbar-active-panel-top"
        "border-toolbar-active-tab"
        "canvas-anim-pane-background"
        "canvas-cell-title-background"
        "window-background"
      ]
    )
    # The canvas: Base.
    // all roles.canvas [
      "background-action-panel"
      "background-button"
      "background-contrast-popover"
      "background-icon-normal"
      "background-normal"
      "background-normal-element"
      "background-normal-element-light"
      "canvas-background"
      "canvas-ruler-margins-background"
      "download-widget-background"
      "menu-background"
      "tab-active-background"
      "tab-default-active-background"
      "tool-button-active-background"
      "tool-button-background"
      "tooltip-background"
    ]
    # Hover: the Surface0 wash.
    // all roles.wash [
      "background-notification-popover"
      "background-scroll-thumb"
      "canvas-anim-pane-button-fill"
      "canvas-anim-pane-button-fill-disabled"
      "canvas-anim-pane-button-fill-hovered"
      "canvas-anim-pane-item-fill-hovered"
      "canvas-cell-title-background-hover"
      "canvas-ruler-background"
      "canvas-scroll-thumb"
      "download-item-hover-background"
      "highlight-button-hover"
      "highlight-comment-hover"
      "highlight-header-button-hover"
      "highlight-scroll-track-hover"
      "menu-item-hover-background"
      "tool-button-hover-background"
      "tooltip-border"
    ]
    # Pressed and selected: Surface1.
    // all roles.selected [
      "canvas-anim-pane-item-fill-selected"
      "canvas-anim-pane-timeline-scroller-fill"
      "canvas-cell-title-background-selected"
      "canvas-scroll-thumb-hover"
      "canvas-scroll-thumb-pressed"
      "highlight-button-pressed"
      "highlight-button-pressed-hover"
      "highlight-comment-pressed"
      "highlight-header-button-pressed"
      "highlight-scroll-thumb-hover"
      "highlight-sidebar-item-pressed"
      "tab-close-hover-dark-background"
      "tab-close-hover-light-background"
      "tab-simple-active-background"
      "tool-button-pressed-background"
    ]
    # Lines: Surface2.
    // all roles.line [
      "border-color-shading"
      "border-contrast-popover"
      "border-divider"
      "border-preview-hover"
      "border-regular-control"
      "border-sidebar-icon"
      "border-toolbar"
      "canvas-anim-pane-play-button-outline"
      "canvas-anim-pane-timeline-ruler-outline"
      "canvas-anim-pane-timeline-ruler-tick"
      "canvas-cell-title-border"
      "canvas-cell-title-border-hover"
      "canvas-cell-title-border-selected"
      "canvas-freeze-line-1px"
      "canvas-page-border"
      "canvas-ruler-border"
      "canvas-scroll-thumb-border"
      "canvas-scroll-thumb-border-hover"
      "canvas-scroll-thumb-border-pressed"
      "download-widget-border"
      "menu-border"
      "menu-separator"
      "tab-divider"
      "window-border"
    ]
    # Off, empty, disabled: Overlay0.
    // all roles.muted [
      "canvas-freeze-line-2px"
      "canvas-high-contrast-disabled"
      "canvas-ruler-handle-border-disabled"
      "canvas-scroll-thumb-target"
      "download-progressbar-background"
      "download-progressbar-background-item-hover"
      "download-scrollbar-handle"
      "menu-text-item-disabled"
    ]
    // all roles.placeholder [ "text-tertiary" ]
    # Secondary text: Subtext0.
    // all roles.secondary [
      "canvas-anim-pane-timeline-scroller-outline"
      "canvas-ruler-handle-border"
      "canvas-ruler-mark"
      "canvas-scroll-arrow"
      "canvas-scroll-thumb-target-hover"
      "canvas-scroll-thumb-target-pressed"
      "canvas-select-all-icon"
      "download-ghost-button-text-pressed"
      "download-ghost-button-text-pressed-item-hover"
      "download-label-text-info"
      "download-label-text-info-item-hover"
      "text-secondary"
    ]
    # Everything you read, and the glyph of an icon: Text.
    // all roles.text [
      "button-normal-opacity"
      "canvas-cell-title-text"
      "canvas-high-contrast"
      "canvas-scroll-arrow-hover"
      "canvas-scroll-arrow-pressed"
      "download-ghost-button-text-hover"
      "download-label-text"
      "icon-normal"
      "icon-normal-pressed"
      "icon-toolbar-header"
      "menu-text"
      "menu-text-item-hover"
      "tab-default-active-text"
      "tab-simple-active-text"
      "text-contrast-background"
      "text-normal"
      "text-normal-pressed"
      "text-pretty"
      "text-toolbar-header"
      "tooltip-text"
    ]
    # Focus and place: the accent.
    // all roles.accent (
      perKind "highlight-toolbar-tab-underline"
      ++ perKind "highlight-header-tab-underline"
      ++ [
        "background-accent-button"
        "background-primary-button"
        "background-primary-dialog-button"
        "border-button-pressed-focus"
        "border-control-focus"
        "border-preview-select"
        "canvas-anim-pane-play-button-fill"
        "download-ghost-button-text"
        "download-progressbar-chunk"
        "highlight-accent-button-hover"
        "highlight-accent-button-pressed"
        "highlight-primary-button-hover"
        "highlight-primary-button-pressed"
        "highlight-primary-dialog-button-hover"
        "highlight-primary-dialog-button-pressed"
        "highlight-text-select"
        "text-link"
        "text-link-active"
        "text-link-hover"
        "text-link-visited"
      ]
    )
    # Text on an accent or a state fill: Crust.
    // all roles.deepest [
      "background-loader"
      "background-scrim"
      "canvas-sheet-view-cell-title-label"
      "canvas-sheet-view-select-all-icon"
      "canvas-dark-cell-title-border"
      "canvas-dark-cell-title-border-hover"
      "canvas-dark-cell-title-border-selected"
      "text-alt-key-hint"
      "text-inverse"
    ]
    # State: failure Red, success Green, needs a person Peach, pending Yellow.
    // all palette.red [
      "border-error"
      "canvas-anim-pane-effect-bar-exit-fill"
      "canvas-anim-pane-effect-bar-exit-outline"
    ]
    // all palette.green [
      "canvas-anim-pane-effect-bar-entrance-fill"
      "canvas-anim-pane-effect-bar-entrance-outline"
      "canvas-dark-cell-title"
      "canvas-sheet-view-cell-background"
      "icon-success"
    ]
    // all palette.teal [
      "canvas-dark-cell-title-hover"
      "canvas-dark-cell-title-selected"
      "canvas-sheet-view-cell-background-hover"
      "canvas-sheet-view-cell-background-pressed"
    ]
    // all palette.peach [
      "background-notification-badge"
      "canvas-anim-pane-effect-bar-emphasis-fill"
      "canvas-anim-pane-effect-bar-emphasis-outline"
      "icon-notification-badge"
    ]
    // all palette.yellow [
      "background-alt-key-hint"
      "background-fill-button"
      "highlight-fill-button-hover"
      "highlight-fill-button-pressed"
    ]
    // all palette.blue [
      "canvas-anim-pane-effect-bar-path-fill"
      "canvas-anim-pane-effect-bar-path-outline"
    ]
    # The hue of each document kind.
    // {
      brand-word = palette.blue;
      brand-cell = palette.green;
      brand-slide = palette.peach;
      brand-pdf = palette.red;
      brand-draw = palette.teal;
      # The document page: the document's own white.
      canvas-content-background = "white";
      # The ONLYOFFICE word mark on the tab bar, light on a dark frame.
      logo-type = "light";
    }
    # Shape: square.
    // all "0" [
      "border-radius-button-base"
      "border-radius-button-normal"
      "border-radius-button-toolbar"
      "border-radius-dataview-item"
      "border-radius-list-files-item"
      "border-radius-sidebar-item"
      "border-radius-sidebar-item-icon"
      "chb-border-radius"
    ]
    # Depth: none. The focus rings drawn as box-shadow stay, as frames.
    // all "none" [
      "shadow-fill-input"
      "shadow-sidebar-item-pressed"
    ]
    # Icons at full strength: hover is the wash, never an alpha.
    // all "1" [
      "component-active-hover-icon-opacity"
      "component-active-icon-opacity"
      "component-hover-icon-opacity"
      "component-normal-icon-opacity"
      "header-component-active-hover-icon-opacity"
      "header-component-active-icon-opacity"
      "header-component-hover-icon-opacity"
      "header-component-normal-icon-opacity"
    ]
    # The active toolbar tab is the 2 px marker, not a fill.
    // {
      toolbar-preferred-tab-style = "line";
      font-family-base = quotedFont;
      font-family-base-custom = quotedFont;
    };
}
