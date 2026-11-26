# The Nextcloud desktop client in the theme of the system (R7).
#
# Where the client takes its colors, read in its 35.0.0 source:
#
#   - The QML windows (Activities, Search, Online status, the tray popup) are
#     drawn with the Fusion style, but the colors of their rows, fields,
#     buttons and borders are literals in the singleton theme/Style/Style.qml
#     (a `darkMode ? dark : light` pair of hex strings and the like), not palette roles.
#     So a qtquickcontrols2.conf palette (QT_QUICK_CONTROLS_CONF), which only
#     feeds the palette, cannot reach them, and the client sets no Qt style
#     sheet for them either. The lever is this override.
#   - The settings window (Qt Widgets) takes its panel fill from
#     Theme::settingsPanelColor(palette), lighter than the window, with the
#     palette's text, and sets a 12px corner radius on the panels, 8px on the
#     toolbar buttons, in one style sheet in src/gui/settingsdialog.cpp. The
#     push buttons are Fusion's, which change look with focus.
#
# The patch replaces, in Style.qml, every literal color by a role (the
# darkMode pair becomes the one dark value, opaque) and every radius by 0, and
# every `radius: N` of the other QML files by 0. In settingsdialog.cpp the
# panel fill becomes Mantle with Text, the radii 0, and the push buttons get
# one rule that holds with and without focus. Each replacement fails the
# build when its text is not found, so a client update that moves a line stops
# here (tests/desktop/nextcloud-theme.nix runs the same patch).
#
# The colors are written as Qt.rgba() in QML and rgb() in the style sheet, so
# the patch holds no hex. The tray and status icons stay the client's own
# (modules/desktop/apps.nix says so).
{
  lib,
  nextcloud-client,
  # { palette, roles, font } of config.ravnix.theme; null is the theme module's
  # own default (Mocha, the Mauve accent).
  theme ? null,
}:
let
  inherit
    (import ../../lib/default-theme.nix { inherit lib; } // (if theme == null then { } else theme))
    palette
    roles
    ;

  bytes =
    hex:
    let
      h = lib.removePrefix "#" hex;
    in
    map (i: lib.fromHexString (builtins.substring i 2 h)) [
      0
      2
      4
    ];
  qml =
    hex:
    let
      b = bytes hex;
    in
    "Qt.rgba(${toString (builtins.elemAt b 0)} / 255, ${toString (builtins.elemAt b 1)} / 255, ${toString (builtins.elemAt b 2)} / 255, 1)";
  qss =
    hex:
    let
      b = bytes hex;
    in
    "rgb(${toString (builtins.elemAt b 0)}, ${toString (builtins.elemAt b 1)}, ${toString (builtins.elemAt b 2)})";

  # Style.qml's colors: name, the role it gets. The client's own values (hex
  # literals, translucent whites) are not named here: the line is found by its
  # property name and replaced whole, and the check refuses any literal left.
  colors = [
    [ "ncBlue" roles.accent ]
    [ "ncHeaderTextColor" roles.text ]
    [ "accentColor" roles.accent ]
    [ "currentUserHeaderColor" roles.dock ]
    [ "currentUserHeaderTextColor" roles.text ]
    [ "wizardWindowBackground" roles.canvas ]
    [ "wizardPrimaryText" roles.text ]
    [ "wizardSecondaryText" roles.secondary ]
    [ "wizardPlaceholderText" roles.placeholder ]
    [ "wizardDisabledText" roles.muted ]
    [ "wizardFieldBackground" roles.dock ]
    [ "wizardFieldBorder" roles.line ]
    [ "wizardRowBackground" roles.dock ]
    [ "wizardRowBorder" roles.wash ]
    [ "wizardRowDisabledBackground" roles.dock ]
    [ "wizardRowDisabledBorder" roles.wash ]
    [ "wizardSelectedBackground" roles.wash ]
    [ "wizardSelectedBorder" roles.line ]
    [ "wizardRadioAccent" roles.accent ]
    [ "wizardRadioDisabled" roles.muted ]
    [ "wizardSecondaryButtonBackground" roles.wash ]
    [ "wizardSecondaryButtonPressed" roles.selected ]
    [ "wizardSecondaryButtonBorder" roles.line ]
    [ "wizardDisabledButtonBackground" roles.dock ]
    [ "wizardDisabledButtonBorder" roles.wash ]
    [ "wizardPrimaryButtonBackground" roles.accent ]
    [ "wizardPrimaryButtonPressed" roles.accent ]
    [ "wizardWarningBorder" palette.peach ]
    [ "wizardWarningText" palette.peach ]
    [ "wizardErrorBorder" palette.red ]
    [ "wizardErrorText" palette.red ]
    [ "wizardAvatarPlaceholder" roles.selected ]
    [ "wizardSelectedText" roles.deepest ]
    [ "listItemHoverBackground" roles.wash ]
    [ "errorBoxBackgroundColor" palette.red ]
    [ "infoBoxBackgroundColor" roles.dock ]
    [ "infoBoxBorderColor" roles.accent ]
    [ "assistantSelectionGradientStart" roles.accent ]
    [ "assistantSelectionGradientEnd" roles.accent ]
  ];
  # Style.qml's radii, which all become 0.
  radii = [
    "trayWindowRadius"
    "halfTrayWindowRadius"
    "trayAccountPopupHoverRadius"
    "wizardDialogRadius"
    "currentAccountButtonRadius"
    "veryRoundedButtonRadius"
    "mediumRoundedButtonRadius"
    "slightlyRoundedButtonRadius"
    "radioButtonCustomRadius"
    "progressBarRadius"
  ];

  styleLines =
    lib.concatMapStringsSep "\n" (
      c: "setprop color ${builtins.elemAt c 0} '${qml (builtins.elemAt c 1)}'"
    ) colors
    + "\n"
    + lib.concatMapStringsSep "\n" (r: "setprop int ${r} 0") radii;

  panel = qss roles.dock;
  text = qss roles.text;
  buttonRule = ''
    /* Buttons: one look, with and without focus */
    "QPushButton, QPushButton:focus, QPushButton:hover, QPushButton:pressed, QPushButton:default {"
    " background: ${qss roles.wash}; color: ${text}; border: 1px solid ${qss roles.line};"
    " border-radius: 0; padding: 4px 10px; outline: none;"
    " }"
    "QPushButton:disabled { color: ${qss roles.muted}; }"
  '';

  # Run in the unpacked source, by postPatch and by tests/desktop/nextcloud-theme.nix.
  themePatch = ''
    # `property TYPE NAME: <anything>` becomes `property TYPE NAME: VALUE`;
    # a property that is not there stops the build.
    setprop() {
      grep -qE "^ *(readonly )?property $1 $2:" theme/Style/Style.qml \
        || { echo "Style.qml has no property $2: the client moved it" >&2; exit 1; }
      sed -i -E "s|^( *(readonly )?property $1 $2:).*|\\1 $3|" theme/Style/Style.qml
    }
    ${styleLines}
    # The literal radii of the other views (status rows, text fields, wizard).
    find src/gui -name '*.qml' -print0 | xargs -0 sed -i -E 's/^( *radius: )[1-9][0-9]*$/\10/'
    corner=border-radius
    grep -q "$corner: [1-9]" src/gui/settingsdialog.cpp || { echo "settingsdialog.cpp has no rounded corner: the client moved it" >&2; exit 1; }
    sed -i -E "s/$corner: [0-9]+px/$corner: 0/g" src/gui/settingsdialog.cpp
    substituteInPlace src/gui/settingsdialog.cpp \
      --replace-fail 'const auto panelColor = Theme::settingsPanelColor(applicationPalette).name();' \
                     'const auto panelColor = QStringLiteral("${panel}");' \
      --replace-fail '#settings_navigation_scroll { background: %2;' '#settings_navigation_scroll { background: %2; color: ${text};' \
      --replace-fail '" background: %2;"' '" background: %2; color: ${text};"' \
      --replace-fail '/* Panels */' ${lib.escapeShellArg buttonRule}
  '';
in
nextcloud-client.overrideAttrs (prev: {
  postPatch = (prev.postPatch or "") + themePatch;
  passthru = (prev.passthru or { }) // {
    inherit themePatch;
  };
})
