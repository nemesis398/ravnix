# The Antigravity desktop App ("the Hub", the Electron window in which the
# agent runs), from the linux-x64 AppImage that Google's App manifest lists on
# its public Storage bucket (until 2.41.3 it listed a .deb as well). nixpkgs has
# no App; its antigravity-ide is the VS Code fork, a different download and
# build. README.md holds the facts Tasks 2.7, 2.8 and 2.9 read: the App's update
# source, its settings directory, the ~/.gemini files it reads, the switch that
# turns its updater off and how it takes a theme.
#
# The AppImage is unpacked and never run: its root is the Electron tree, and
# usr/share holds the icon. autoPatchelf patches the ELFs, and the wrapper sets
# the App's updater off by seeding autoCheckForUpdates into app_storage.json
# (unless the user already set it), unsets APPIMAGE so AppImageUpdater stays
# inactive, and adds --ozone-platform-hint=auto. No --no-sandbox is added: the store's
# chrome-sandbox cannot be setuid, so the App uses the user-namespace sandbox,
# as the other Chromium builds of ravnix do.
{
  lib,
  stdenv,
  fetchurl,
  appimageTools,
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

  # { version; url; sha512; } of the AppImage the App manifest lists;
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

  # Rewrites resources/app.asar in place: extracts it, checks package.json
  # (main must be dist/main.js and type must not be module, or the require on
  # line 2 of an ES module would throw before the App starts), adds
  # ravnix-theme.js and the stylesheet to dist/, requires ravnix-theme.js on
  # line 2 of dist/main.js (only when line 1 is the anchor "use strict";,
  # else it fails naming the anchor), packs into a temporary asar, checks its
  # unpacked set equals the original's, and replaces only app.asar. The
  # original app.asar.unpacked tree stays untouched (the patch only adds
  # packed files), so its file modes survive. APP_ASAR and CSS are the
  # arguments.
  patchAsar = writeShellScript "antigravity-app-patch-asar" ''
    set -eu
    export PATH="${
      lib.makeBinPath [
        asar
        coreutils
        gawk
        gnused
        jq
      ]
    }''${PATH:+:$PATH}"
    if [ "$#" -ne 2 ]; then
      printf 'usage: %s APP_ASAR CSS\n' "$0" >&2
      exit 2
    fi
    asar_file=$1
    css=$2
    js=${./ravnix-theme.js}

    unpacked="$(asar list -i "$asar_file" | sed -n 's/^unpack *: //p')"

    new_asar="$asar_file.new"
    work="$(mktemp -d "$PWD/ravnix-theme.XXXXXX")"
    trap 'rm -r -- "$work" "$new_asar" "$new_asar.unpacked" 2>/dev/null || true' EXIT
    asar extract "$asar_file" "$work"

    pkg="$work/package.json"
    if [ ! -f "$pkg" ]; then
      printf '%s\n' 'antigravity-app: cannot theme the App: package.json is missing from the asar' >&2
      exit 1
    fi
    if ! main_field="$(jq -r '.main' "$pkg" 2>/dev/null)"; then
      printf '%s\n' 'antigravity-app: cannot theme the App: package.json is not valid JSON' >&2
      exit 1
    fi
    if [ "$main_field" != "dist/main.js" ]; then
      printf 'antigravity-app: cannot theme the App: package.json main is %s, not dist/main.js\n' "$main_field" >&2
      exit 1
    fi
    if ! type_field="$(jq -r '.type' "$pkg" 2>/dev/null)"; then
      printf '%s\n' 'antigravity-app: cannot theme the App: package.json is not valid JSON' >&2
      exit 1
    fi
    if [ "$type_field" = "module" ]; then
      printf '%s\n' 'antigravity-app: cannot theme the App: package.json type is module; require() on line 2 of dist/main.js would fail' >&2
      exit 1
    fi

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
      pattern="$(printf '%s\n' "$unpacked" \
        | sed -e '/^$/d' -e 's/[][*?{},]/\\&/g' -e 's/^/**/' \
        | paste -sd, -)"
      case $pattern in
        *,*) pattern="{$pattern}" ;;
      esac
    fi

    if [ -n "$pattern" ]; then
      asar pack "$work" "$new_asar" --unpack "$pattern"
    else
      asar pack "$work" "$new_asar"
    fi

    new_unpacked="$(asar list -i "$new_asar" | sed -n 's/^unpack *: //p')"
    if [ "$(printf '%s\n' "$unpacked" | sed '/^$/d' | sort)" != "$(printf '%s\n' "$new_unpacked" | sed '/^$/d' | sort)" ]; then
      printf '%s\n' 'antigravity-app: cannot theme the App: the repacked asar unpacked set differs from the original' >&2
      exit 1
    fi

    mv -f -- "$new_asar" "$asar_file"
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

  src = appimageTools.extract {
    pname = "antigravity-app";
    inherit (pin) version;
    src = fetchurl {
      url = pinRule.checkUrl "antigravity-app" pin.url;
      hash = "sha512-" + pin.sha512;
    };
  };

  nativeBuildInputs = [
    autoPatchelfHook
    makeWrapper
  ];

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

    mkdir -p "$out/lib/antigravity-app" "$out/bin" "$out/share/applications"
    icon=usr/share/icons/hicolor/512x512/apps/antigravity-app.png
    install -Dm644 "$icon" "$out/share/icons/hicolor/512x512/apps/antigravity-app.png"

    # What makes an AppImage of the tree: its starter, its menu entry and
    # libraries that nixpkgs has.
    rm -r AppRun .DirIcon antigravity-app.desktop antigravity-app.png usr
    cp -a . "$out/lib/antigravity-app/"

    # A marker here would send electron-updater to another updater than its
    # AppImage one, which does nothing without APPIMAGE.
    if [ -e "$out/lib/antigravity-app/resources/package-type" ]; then
      echo "antigravity-app: the AppImage has a resources/package-type now" >&2
      exit 1
    fi

    ${lib.optionalString (themeCss != null) ''
      ${patchAsar} "$out/lib/antigravity-app/resources/app.asar" "${themeCss}"
    ''}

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
    StartupWMClass=antigravity-app
    MimeType=x-scheme-handler/antigravity;
    Categories=Development;
    Keywords=antigravity;agent;ai;
    EOF

    makeWrapper "$out/lib/antigravity-app/antigravity-app" "$out/bin/antigravity-app" \
      --prefix PATH : "${
        lib.makeBinPath [
          coreutils
          jq
        ]
      }" \
      --unset APPIMAGE \
      --run "${seedUpdaterOff} || true" \
      --add-flags "--ozone-platform-hint=auto"

    runHook postInstall
  '';

  passthru = {
    inherit
      pin
      seedUpdaterOff
      patchAsar
      themeCss
      ;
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
