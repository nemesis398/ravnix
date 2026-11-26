# The Nextcloud client in the theme (packages/nextcloud-client, R7). The check
# runs the package's patch on a copy of the client's source, as the build does,
# and then:
#
#   - loads the patched Style.qml in a headless Qt Quick run (QT_QPA_PLATFORM=
#     offscreen, the software renderer), with a stand-in for the client's C++
#     types it imports, and compares every color and radius it exposes with the
#     roles: the QML views draw from these. The same run on the unpatched source
#     must differ, or the check proves nothing ("today's colors");
#   - reads the patched settings window's style sheet: the panels are Mantle
#     with Text, no radius but 0 is left, and the push buttons have one rule that
#     names the focused state as well;
#   - renders a swatch of the views' rows, fields and buttons from the patched
#     style to a PNG (the result of this check, $out/style.png);
#   - has the host install the patched client, in the profile and as the
#     service's package.
#
# A client update that moves a patched line fails this check, which runs the
# same patch on its own copy of the source, and the package's build: every
# replacement fails when its text is missing.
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
  host = inputs.nixpkgs.lib.nixosSystem {
    inherit system;
    modules = hostModules ++ [ self.nixosModules.desktop ];
  };
  inherit (host.config.ravnix.theme) roles palette;
  themed = self.packages.${system}.nextcloud-client;
  installed = lib.filter (p: lib.getName p == "nextcloud-client") host.config.environment.systemPackages;
  client = pkgs.nextcloud-client;

  patched =
    pkgs.runCommand "nextcloud-themed-source" { nativeBuildInputs = [ pkgs.findutils ]; } ''
      cp -r ${client.src} src-copy
      chmod -R u+w src-copy
      cd src-copy
      ${themed.themePatch}
      mkdir $out
      cp -r theme src $out/
    '';

  # What the QML run must report: property, expected color.
  expected = {
    wizardWindowBackground = roles.canvas;
    wizardPrimaryText = roles.text;
    wizardSecondaryText = roles.secondary;
    wizardPlaceholderText = roles.placeholder;
    wizardDisabledText = roles.muted;
    wizardFieldBackground = roles.dock;
    wizardFieldBorder = roles.line;
    wizardRowBackground = roles.dock;
    wizardRowBorder = roles.wash;
    wizardSelectedBackground = roles.wash;
    wizardRadioAccent = roles.accent;
    wizardSecondaryButtonBackground = roles.wash;
    wizardSecondaryButtonBorder = roles.line;
    wizardPrimaryButtonBackground = roles.accent;
    wizardPrimaryButtonPressed = roles.accent;
    wizardWarningText = palette.peach;
    wizardErrorText = palette.red;
    wizardSelectedText = roles.deepest;
    listItemHoverBackground = roles.wash;
    errorBoxBackgroundColor = palette.red;
    infoBoxBorderColor = roles.accent;
    accentColor = roles.accent;
    ncBlue = roles.accent;
  };
  radii = [
    "trayWindowRadius"
    "halfTrayWindowRadius"
    "trayAccountPopupHoverRadius"
    "wizardDialogRadius"
    "wizardTextInputRadius"
    "currentAccountButtonRadius"
    "veryRoundedButtonRadius"
    "mediumRoundedButtonRadius"
    "slightlyRoundedButtonRadius"
    "radioButtonCustomRadius"
    "progressBarRadius"
  ];
  rgb =
    hex:
    let
      h = lib.removePrefix "#" hex;
      byte = i: toString (lib.fromHexString (builtins.substring i 2 h));
    in
    "rgb(${byte 0}, ${byte 2}, ${byte 4})";

  # The client's C++ types that Style.qml imports, as plain singletons.
  stubs = pkgs.runCommand "nextcloud-style-stubs" { } ''
    d=$out/com/nextcloud/desktopclient
    mkdir -p $d
    printf 'module com.nextcloud.desktopclient\nsingleton Theme 1.0 Theme.qml\nsingleton UserModel 1.0 UserModel.qml\n' > $d/qmldir
    cat > $d/Theme.qml <<'QML'
    pragma Singleton
    import QtQuick
    QtObject {
        property color wizardHeaderBackgroundColor: "steelblue"
        property color wizardHeaderTitleColor: "white"
        property bool darkMode: true
        property url stateOnlineImageSource: ""
        property url stateOfflineImageSource: ""
    }
    QML
    cat > $d/UserModel.qml <<'QML'
    pragma Singleton
    import QtQuick
    QtObject { property var currentUser: null }
    QML
  '';

  probeProps = lib.attrNames expected ++ radii;
  probe = pkgs.writeText "probe.qml" ''
    import QtQuick
    import Style
    Item {
      Component.onCompleted: {
        ${lib.concatMapStringsSep "\n    " (p: ''console.log("P ${p}=" + Style.${p});'') probeProps}
        Qt.quit()
      }
    }
  '';

  swatch = pkgs.writeText "swatch.qml" ''
    import QtQuick
    import QtQuick.Window
    import Style
    Window {
      id: win
      visible: true; width: 640; height: 420; color: Style.wizardWindowBackground
      Rectangle {
        id: root; anchors.fill: parent; color: Style.wizardWindowBackground
        Text { x: 20; y: 14; text: "Online status"; color: Style.wizardPrimaryText; font.pixelSize: 22 }
        Column {
          x: 20; y: 56; spacing: 8; width: parent.width - 40
          Repeater {
            model: [ "Online", "Away", "Do not disturb", "Invisible" ]
            Rectangle {
              width: parent.width; height: 40
              color: index === 3 ? Style.wizardSelectedBackground : Style.wizardRowBackground
              radius: Style.mediumRoundedButtonRadius
              border.width: 1; border.color: index === 3 ? Style.accentColor : Style.wizardRowBorder
              Text { x: 14; anchors.verticalCenter: parent.verticalCenter; text: modelData; color: Style.wizardPrimaryText; font.pixelSize: 15 }
              Text { anchors.right: parent.right; anchors.rightMargin: 14; anchors.verticalCenter: parent.verticalCenter
                     text: "secondary"; color: Style.wizardSecondaryText; font.pixelSize: 13 }
            }
          }
        }
        Rectangle {
          x: 20; y: 240; width: parent.width - 40; height: 40
          color: Style.wizardFieldBackground; border.width: 1; border.color: Style.wizardFieldBorder
          radius: Style.wizardTextInputRadius
          Text { x: 14; anchors.verticalCenter: parent.verticalCenter; text: "What is your status?"; color: Style.wizardPlaceholderText; font.pixelSize: 15 }
        }
        Rectangle {
          x: 20; y: 310; width: 200; height: 40
          color: Style.wizardSecondaryButtonBackground; border.width: 1; border.color: Style.wizardSecondaryButtonBorder
          radius: Style.slightlyRoundedButtonRadius
          Text { anchors.centerIn: parent; text: "Clear status message"; color: Style.wizardPrimaryText; font.pixelSize: 15 }
        }
        Rectangle {
          x: 420; y: 310; width: 200; height: 40
          color: Style.wizardPrimaryButtonBackground; radius: Style.slightlyRoundedButtonRadius
          Text { anchors.centerIn: parent; text: "Set status message"; color: Style.wizardSelectedText; font.pixelSize: 15 }
        }
      }
      Timer {
        interval: 300; running: true
        onTriggered: root.grabToImage(function (r) { r.saveToFile("@OUT@"); Qt.quit() })
      }
    }
  '';

  fonts = pkgs.makeFontsConf { fontDirectories = [ pkgs.dejavu_fonts ]; };
in
assert
  installed != [ ] && (lib.head installed).drvPath == themed.drvPath
  || throw "the host does not install packages/nextcloud-client";
assert
  (lib.head (lib.attrValues host.config.home-manager.users)).services.nextcloud-client.package.drvPath
  == themed.drvPath
  || throw "services.nextcloud-client does not start packages/nextcloud-client";
pkgs.runCommand "desktop-nextcloud-theme"
  {
    nativeBuildInputs = [
      pkgs.gnugrep
      pkgs.qt6.qtdeclarative
    ];
    QT_QPA_PLATFORM = "offscreen";
    QT_QUICK_BACKEND = "software";
    QT_FORCE_STDERR_LOGGING = "1";
    QML_IMPORT_PATH = "${pkgs.qt6.qtdeclarative}/lib/qt-6/qml";
    QT_PLUGIN_PATH = "${pkgs.qt6.qtbase}/lib/qt-6/plugins";
    FONTCONFIG_FILE = fonts;
    XDG_RUNTIME_DIR = "/tmp";
    HOME = "/tmp";
  }
  ''
    failed=0
    fail() { printf 'FAIL: %s\n' "$*"; failed=1; }

    run_probe() {
      qml -I ${stubs} -I "$1/theme" ${probe} 2>&1
    }
    prop() { printf '%s\n' "$1" | sed -n "s/^.*P $2=//p" | head -n1; }

    # 1. The unpatched client: the colors are not the roles (the check fails on
    #    today's colors, so it can fail).
    old=$(run_probe ${client.src}) || fail "the probe does not run on the unpatched source: $old"
    [ "$(prop "$old" wizardWindowBackground)" != "$(printf '%s' '${roles.canvas}')" ] \
      || fail "the unpatched source already has the theme's canvas; the check proves nothing"
    [ "$(prop "$old" mediumRoundedButtonRadius)" != 0 ] || fail "the unpatched source has no radius; the check proves nothing"

    # 2. The patched style, in the roles.
    new=$(run_probe ${patched}) || fail "the probe does not run on the patched source: $new"
    ${lib.concatStringsSep "\n" (
      lib.mapAttrsToList (n: v: ''
        [ "$(prop "$new" ${n})" = "${lib.toLower v}" ] || fail "${n} is $(prop "$new" ${n}), not ${v}"
      '') expected
    )}
    ${lib.concatMapStringsSep "\n" (n: ''
      [ "$(prop "$new" ${n})" = 0 ] || fail "${n} is $(prop "$new" ${n}), not 0"
    '') radii}

    # 3. No literal radius is left in the views' QML.
    if grep -rEn '^ *radius: [1-9]' ${patched}/src/gui --include=*.qml; then fail "a QML view keeps a radius"; fi

    # 4. The settings window: Mantle panels with Text, square, one button look.
    f=${patched}/src/gui/settingsdialog.cpp
    grep -qF 'const auto panelColor = QStringLiteral("${rgb roles.dock}");' $f || fail "the panels are not Mantle"
    [ "$(grep -cF 'color: ${rgb roles.text};' $f)" -ge 3 ] || fail "the panels do not set Text"
    if grep -qE 'border-radius: [1-9]' $f; then fail "the settings window keeps a radius"; fi
    grep -qF 'QPushButton, QPushButton:focus, QPushButton:hover, QPushButton:pressed, QPushButton:default {' $f \
      || fail "the buttons have no one-look rule"
    grep -qF 'background: ${rgb roles.wash}; color: ${rgb roles.text}; border: 1px solid ${rgb roles.line};' $f \
      || fail "the buttons are not Surface0 with Text"
    if grep -qF 'Theme::settingsPanelColor(applicationPalette)' $f; then fail "the panel fill still follows the palette"; fi

    # 5a. Nothing literal is left in Style.qml: no color string, no translucent
    #     Qt.rgba (the patch's own end in ", 1)").
    if grep -nE '"#[0-9a-fA-F]{3,8}"' ${patched}/theme/Style/Style.qml; then fail "Style.qml keeps a color literal"; fi
    if grep -nE 'Qt\.rgba\([0-9]' ${patched}/theme/Style/Style.qml | grep -vE ', 1\)$'; then fail "Style.qml keeps a translucent color"; fi

    # 5b. A client that moved a property stops the patch: the same patch on a
    #     copy without one of the lines must fail.
    cp -r ${client.src} moved
    chmod -R u+w moved
    ( cd moved
      sed -i '/trayWindowRadius/d' theme/Style/Style.qml
      ${themed.themePatch} ) >/dev/null 2>&1 && fail "the patch passes on a Style.qml without trayWindowRadius"

    # 5c. No hex in what the patch put in.
    if grep -E 'Qt.rgba\(|rgb\(' $f ${patched}/theme/Style/Style.qml | grep -E '#[0-9a-fA-F]{3,8}'; then fail "a hex color in the patch"; fi

    # 6. The swatch, rendered headless from the patched style.
    mkdir $out
    sed "s|@OUT@|$out/style.png|" ${swatch} > swatch.qml
    qml -I ${stubs} -I ${patched}/theme swatch.qml 2>&1 | tail -n 5
    [ -s $out/style.png ] || fail "no swatch was rendered"

    [ "$failed" = 0 ] || { rm -rf $out; exit 1; }
  ''
