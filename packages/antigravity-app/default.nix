# The Antigravity desktop App ("the Hub", the Electron window in which the
# agent runs), from the linux-x64 .deb Google's App manifest lists on its
# public Storage bucket. nixpkgs has no App; its antigravity-ide is the VS
# Code fork, a different download and build. README.md holds the facts Tasks
# 2.7, 2.8 and 2.9 read: the App's update source, its settings directory, the
# ~/.gemini files it reads, the switch that turns its updater off and how it
# takes a theme.
#
# The .deb is unpacked with dpkg-deb -x: opt/Antigravity is the Electron tree
# and usr/share holds the icon. autoPatchelf patches the ELFs, the .deb's
# resources/package-type marker is deleted so electron-updater falls back to
# AppImageUpdater, and the wrapper sets the App's updater off by seeding
# autoCheckForUpdates into app_storage.json (unless the user already set it),
# unsets APPIMAGE so AppImageUpdater stays inactive, and adds
# --ozone-platform-hint=auto. No --no-sandbox is added: the store's
# chrome-sandbox cannot be setuid, so the App uses the user-namespace sandbox,
# as the other Chromium builds of ravnix do.
{
  lib,
  stdenv,
  fetchurl,
  dpkg,
  autoPatchelfHook,
  makeWrapper,
  writeShellScript,
  asar,
  jq,
  coreutils,
  gawk,
  gnused,

  alsa-lib,
  at-spi2-atk,
  cairo,
  cups,
  dbus,
  expat,
  gdk-pixbuf,
  glib,
  gtk3,
  libgbm,
  libGL,
  libnotify,
  libpulseaudio,
  libsecret,
  libxkbcommon,
  nspr,
  nss,
  pango,
  pipewire,
  speechd-minimal,
  systemdLibs,
  wayland,
  libx11,
  libxcomposite,
  libxdamage,
  libxext,
  libxfixes,
  libxi,
  libxrandr,
  libxrender,
  libxscrnsaver,
  libxtst,
  libxcursor,
  libxcb,
  libxshmfence,

  # { version; url; sha512; } of the .deb the App manifest lists;
  # lib.importJSON ./pin.json.
  pin ? lib.importJSON ./pin.json,
  # A stylesheet path (modules/desktop/antigravity-app-theme.nix) to inject
  # into the App's UI at build time; null builds the App as it ships.
  themeCss ? null,
}:
let
  pinRule = import ../../lib/antigravity-pin.nix { inherit lib; };
  # Runs before the App and gives it the updater's off switch unless the user
  # already chose a value. app_storage.json is the App's StorageManager file;
  # SettingsService reads autoCheckForUpdates as the string 'true'/'false'
  # (README.md, the facts). A missing, unreadable or corrupt file is left as
  # it is, never replaced.
  seedUpdaterOff = writeShellScript "antigravity-app-updater-off" ''
    storage="''${XDG_CONFIG_HOME:-$HOME/.config}/Antigravity/app_storage.json"
    if [ -e "$storage" ]; then
      [ -f "$storage" ] || exit 0
      ${jq}/bin/jq -e 'type == "object"' "$storage" >/dev/null 2>&1 || exit 0
      ${jq}/bin/jq -e '.["autoCheckForUpdates"] != null' "$storage" >/dev/null 2>&1 && exit 0
      tmp="$(mktemp "$storage.XXXXXX")" || exit 0
      if ${jq}/bin/jq '. + {autoCheckForUpdates: "false"}' "$storage" > "$tmp" 2>/dev/null; then
        mv "$tmp" "$storage" || rm -f "$tmp"
      else
        rm -f "$tmp"
      fi
    else
      mkdir -p "$(dirname "$storage")" || exit 0
      tmp="$storage.$$"
      printf '{\n  "autoCheckForUpdates": "false"\n}\n' > "$tmp" || exit 0
      mv "$tmp" "$storage" || rm -f "$tmp"
    fi
    exit 0
  '';

  # Rewrites resources/app.asar in place: extracts it, adds ravnix-theme.js
  # and the stylesheet to dist/, requires ravnix-theme.js on line 2 of
  # dist/main.js (only when line 1 is the anchor "use strict";, else it fails
  # naming the anchor), and repacks with the same unpacked files so
  # app.asar.unpacked keeps working. APP_ASAR and CSS are the arguments.
  patchAsar = writeShellScript "antigravity-app-patch-asar" ''
    set -eu
    export PATH="${lib.makeBinPath [
      asar
      coreutils
      gawk
      gnused
    ]}''${PATH:+:$PATH}"
    if [ "$#" -ne 2 ]; then
      printf 'usage: %s APP_ASAR CSS\n' "$0" >&2
      exit 2
    fi
    asar_file=$1
    css=$2
    js=${./ravnix-theme.js}

    work=""
    cleanup() {
      if [ -n "$work" ] && [ -d "$work" ]; then
        rm -r -- "$work" 2>/dev/null || true
      fi
    }
    trap cleanup EXIT

    unpacked="$(asar list -i "$asar_file" | sed -n 's/^unpack *: //p')"

    work="$(mktemp -d "$PWD/ravnix-theme.XXXXXX")"
    asar extract "$asar_file" "$work"

    mkdir -p "$work/dist"
    cp "$js" "$work/dist/ravnix-theme.js"
    cp "$css" "$work/dist/ravnix-theme.css"

    main="$work/dist/main.js"
    if [ ! -f "$main" ]; then
      printf '%s\n' 'antigravity-app: cannot theme the App: dist/main.js is missing (the anchor line is "use strict";)' >&2
      exit 1
    fi
    first="$(head -n 1 "$main")"
    if [ "$first" != '"use strict";' ]; then
      printf 'antigravity-app: cannot theme the App: dist/main.js line 1 is %s, not the anchor line "use strict";\n' "$first" >&2
      exit 1
    fi
    awk "NR == 1 { print; print \"require('./ravnix-theme.js');\"; next } { print }" "$main" > "$main.new"
    mv -- "$main.new" "$main"

    pattern=""
    if [ -n "$unpacked" ]; then
      while IFS= read -r rel; do
        [ -n "$rel" ] || continue
        esc="$(printf '%s' "$rel" | sed 's/[][*?{},]/\\&/g')"
        esc="**$esc"
        if [ -z "$pattern" ]; then
          pattern=$esc
        else
          pattern="$pattern,$esc"
        fi
      done <<< "$unpacked"
      case $pattern in
        *,*) pattern="{$pattern}" ;;
      esac
    fi

    if [ -e "$asar_file.unpacked" ]; then
      rm -r -- "$asar_file.unpacked"
    fi

    if [ -n "$pattern" ]; then
      asar pack "$work" "$asar_file" --unpack "$pattern"
    else
      asar pack "$work" "$asar_file"
    fi
  '';

  themeStep = lib.optionalString (themeCss != null) ''
    ${patchAsar} "$out/lib/antigravity-app/resources/app.asar" "${themeCss}"
  '';

  runtimeLibs = [
    libGL
    libnotify
    libpulseaudio
    libsecret
    libxscrnsaver
    libxtst
    pipewire
    speechd-minimal
    stdenv.cc.cc.lib
    wayland
  ];
in
stdenv.mkDerivation {
  pname = "antigravity-app";
  inherit (pin) version;

  src = fetchurl {
    url = pinRule.checkUrl "antigravity-app" pin.url;
    hash = "sha512-" + pin.sha512;
  };

  nativeBuildInputs = [
    autoPatchelfHook
    dpkg
    makeWrapper
  ];

  unpackPhase = ''
    runHook preUnpack
    mkdir -p unpacked
    dpkg-deb -x "$src" unpacked
    runHook postUnpack
  '';

  sourceRoot = "unpacked";

  buildInputs = [
    alsa-lib
    at-spi2-atk
    cairo
    cups
    dbus
    expat
    gdk-pixbuf
    glib
    gtk3
    libgbm
    libxkbcommon
    nspr
    nss
    pango
    systemdLibs
    libx11
    libxcomposite
    libxdamage
    libxext
    libxfixes
    libxi
    libxrandr
    libxrender
    libxscrnsaver
    libxcursor
    libxcb
    libxshmfence
  ];

  runtimeDependencies = runtimeLibs;

  # libffmpeg.so is bundled next to the executable and found through the
  # binary's own $ORIGIN rpath, which is kept.
  autoPatchelfIgnoreMissingDeps = [ "libffmpeg.so" ];
  appendRunpaths = [ "$ORIGIN" ];

  dontConfigure = true;
  dontBuild = true;

  installPhase = ''
    runHook preInstall

    mkdir -p "$out/lib/antigravity-app" "$out/bin" \
      "$out/share/applications" \
      "$out/share/icons/hicolor/512x512/apps"
    cp -a opt/Antigravity/. "$out/lib/antigravity-app/"

    # The .deb marks itself as its deb package type; deleting the marker keeps
    # electron-updater on its inert AppImage path, which needs no APPIMAGE.
    rm -f "$out/lib/antigravity-app/resources/package-type"

    ${themeStep}

    install -Dm644 usr/share/icons/hicolor/512x512/apps/antigravity.png \
      "$out/share/icons/hicolor/512x512/apps/antigravity-app.png"

    cat > "$out/share/applications/antigravity-app.desktop" <<EOF
    [Desktop Entry]
    Type=Application
    Version=1.5
    Name=Antigravity
    GenericName=Agentic Desktop Application
    Comment=Antigravity - Agentic Desktop Application
    Exec=$out/bin/antigravity-app %U
    Icon=antigravity-app
    Terminal=false
    StartupNotify=true
    StartupWMClass=Antigravity
    MimeType=x-scheme-handler/antigravity;
    Categories=Development;
    Keywords=antigravity;agent;ai;
    EOF

    makeWrapper "$out/lib/antigravity-app/antigravity" "$out/bin/antigravity-app" \
      --prefix PATH : "${lib.makeBinPath [
        coreutils
        jq
      ]}" \
      --unset APPIMAGE \
      --run "${seedUpdaterOff} || true" \
      --add-flags "--ozone-platform-hint=auto"

    runHook postInstall
  '';

  passthru = {
    inherit pin seedUpdaterOff patchAsar themeCss;
  };

  meta = {
    description = "Antigravity, the agent-first desktop application";
    homepage = "https://antigravity.google";
    downloadPage = "https://antigravity.google/download";
    license = lib.licenses.unfree;
    sourceProvenance = with lib.sourceTypes; [
      binaryNativeCode
      binaryBytecode
    ];
    platforms = [ "x86_64-linux" ];
    mainProgram = "antigravity-app";
  };
}
