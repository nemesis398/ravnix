# antigravity-app (packages/antigravity-app): the desktop App's AppImage builds,
# its Electron binary and language server have their ELF interpreter in the
# store, the version in the packaged app.asar's package.json is the pin's, the
# desktop entry's Exec points into the package, no package-type marker is
# there, and a pin with a URL outside the accepted prefix is refused at
# evaluation with a message naming it.
{
  self,
  inputs,
  pkgs,
  lib,
  system,
  ...
}:
let
  package = self.packages.${system}.antigravity-app;
  pin = package.passthru.pin;
  pinRule = import ../../lib/antigravity-pin.nix { inherit lib; };
  acceptedPrefix = pinRule.prefix;
  version = pin.version;

  failures =
    lib.optional (package.version != version) (
      "the package version is ${package.version}, and the pin's is ${version}"
    )
    ++ lib.optional (package.meta.mainProgram != "antigravity-app") (
      "meta.mainProgram is ${toString package.meta.mainProgram}, not antigravity-app"
    )
    ++ lib.optional (package.meta.license.free or true) (
      "meta.license is free (${toString package.meta.license}), and the App is unfree"
    )
    ++ lib.optional (!(lib.hasPrefix acceptedPrefix pin.url)) (
      "the pin's URL is outside the accepted prefix: ${pin.url}"
    );

  badUrls = [
    "https://example.invalid/antigravity-app/${version}/linux-x64/Antigravity.AppImage"
    "${acceptedPrefix}../other-bucket/Antigravity.AppImage"
    "${acceptedPrefix}antigravity-app/./x/Antigravity.AppImage"
    "${acceptedPrefix}antigravity-app/x%2F..%2Fy.AppImage"
    "${acceptedPrefix}"
  ];
in
pkgs.runCommand "packages-antigravity-app"
  {
    nativeBuildInputs = [
      pkgs.asar
      pkgs.coreutils
      pkgs.desktop-file-utils
      pkgs.diffutils
      pkgs.gnugrep
      pkgs.jq
      pkgs.nix
      pkgs.patchelf
    ];
    inherit package;
  }
  (
    if failures != [ ] then
      ''
        printf '%s\n' ${lib.escapeShellArgs failures} >&2
        exit 1
      ''
    else
      ''
        fail() {
          echo "antigravity-app: $*" >&2
          exit 1
        }

        # The wrapper and the two executables inside the unpacked tree.
        test -x "$package/bin/antigravity-app" || fail "bin/antigravity-app is missing or not executable"
        test -x "$package/lib/antigravity-app/antigravity-app" || fail "lib/antigravity-app/antigravity-app is missing or not executable"
        test -x "$package/lib/antigravity-app/resources/bin/language_server" \
          || fail "resources/bin/language_server is missing or not executable"

        # The wrapper unsets APPIMAGE and runs the updater seed before the App.
        seed='${package.passthru.seedUpdaterOff}'
        wrapper="$package/bin/antigravity-app"
        grep -qxF 'unset APPIMAGE' "$wrapper" \
          || fail "the wrapper does not unset APPIMAGE"
        grep -qxF "$seed || true" "$wrapper" \
          || fail "the wrapper does not run the updater seed"
        seed_line=$(grep -nFx "$seed || true" "$wrapper" | cut -d: -f1)
        exec_at=$(grep -n '^exec ' "$wrapper" | cut -d: -f1)
        [ -n "$seed_line" ] && [ -n "$exec_at" ] && [ "$seed_line" -lt "$exec_at" ] \
          || fail "the wrapper does not run the updater seed before the App"

        # The updater seed: an existing switch is kept, a corrupt file is left
        # alone, a fresh file is written with "false", and an existing object
        # without the key gains it while its other fields stay.
        seedroot=$PWD/seed
        seed_run() {
          env HOME="$seedroot/home" XDG_CONFIG_HOME="$1" "$seed"
        }

        mkdir -p "$seedroot/kept/Antigravity"
        printf '{"autoCheckForUpdates":"true","theme":"dark"}\n' >"$seedroot/kept/Antigravity/app_storage.json"
        cp "$seedroot/kept/Antigravity/app_storage.json" seed-kept-before
        seed_run "$seedroot/kept" || fail "the updater seed failed on an existing switch"
        cmp -s "$seedroot/kept/Antigravity/app_storage.json" seed-kept-before \
          || fail "the updater seed changed an existing autoCheckForUpdates"

        mkdir -p "$seedroot/corrupt/Antigravity"
        printf '{"autoCheckForUpdates":' >"$seedroot/corrupt/Antigravity/app_storage.json"
        cp "$seedroot/corrupt/Antigravity/app_storage.json" seed-corrupt-before
        seed_run "$seedroot/corrupt" || fail "the updater seed failed on a corrupt app_storage.json"
        cmp -s "$seedroot/corrupt/Antigravity/app_storage.json" seed-corrupt-before \
          || fail "the updater seed touched a corrupt app_storage.json"

        seed_run "$seedroot/fresh" || fail "the updater seed failed on a fresh home"
        test -f "$seedroot/fresh/Antigravity/app_storage.json" \
          || fail "the updater seed wrote no app_storage.json"
        jq -e '.["autoCheckForUpdates"] == "false" and length == 1' \
          "$seedroot/fresh/Antigravity/app_storage.json" >/dev/null \
          || fail "a fresh app_storage.json does not hold autoCheckForUpdates false"

        mkdir -p "$seedroot/add/Antigravity"
        printf '{"lastCheck":"2026-01-01"}\n' >"$seedroot/add/Antigravity/app_storage.json"
        seed_run "$seedroot/add" || fail "the updater seed failed on an object without the key"
        jq -e '.["autoCheckForUpdates"] == "false" and .lastCheck == "2026-01-01"' \
          "$seedroot/add/Antigravity/app_storage.json" >/dev/null \
          || fail "the updater seed did not add autoCheckForUpdates to an existing object"

        # Without a package-type marker electron-updater stays on its inert
        # AppImage path.
        test ! -e "$package/lib/antigravity-app/resources/package-type" \
          || fail "resources/package-type is in the tree"

        # Every ELF with an interpreter runs from the store's loader.
        for elf in \
          "$package/lib/antigravity-app/antigravity-app" \
          "$package/lib/antigravity-app/chrome_crashpad_handler" \
          "$package/lib/antigravity-app/resources/bin/language_server"; do
          interp=$(patchelf --print-interpreter "$elf")
          case "$interp" in
            /nix/store/*) ;;
            *) fail "$elf keeps the interpreter $interp" ;;
          esac
        done

        # The version in app.asar's package.json is the pin's.
        mkdir work
        cd work
        asar extract-file "$package/lib/antigravity-app/resources/app.asar" package.json
        version=$(jq -r '.version // empty' package.json)
        [ "$version" = "${version}" ] || fail "app.asar names version '$version', the pin ${version}"

        # The App names its windows after the desktop entry.
        [ "$(jq -r .desktopName package.json)" = antigravity-app.desktop ] \
          || fail "the App's desktopName is $(jq -r .desktopName package.json), and the entry is antigravity-app.desktop"

        # The desktop entry runs the wrapper in the package, validates, and the
        # icon it names is installed.
        desktop="$package/share/applications/antigravity-app.desktop"
        test -f "$desktop" || fail "antigravity-app.desktop is missing"
        desktop-file-validate "$desktop" || fail "antigravity-app.desktop does not validate"
        grep -q '^Exec=' "$desktop" || fail "antigravity-app.desktop has no Exec"
        exec_line=$(grep -m1 '^Exec=' "$desktop")
        case "$exec_line" in
          "Exec=$package/bin/antigravity-app"*) ;;
          *) fail "the desktop entry's Exec does not point into the package: $exec_line" ;;
        esac
        test -f "$package/share/icons/hicolor/512x512/apps/antigravity-app.png" \
          || fail "the 512x512 icon is missing"

        # A pin with any of the five bad URLs is refused, naming the prefix.
        export HOME=$TMPDIR NIX_STATE_DIR=$TMPDIR/state NIX_LOG_DIR=$TMPDIR/log
        failed=0
        badPinExpr() {
          printf '%s' "let pkgs = import ${inputs.nixpkgs} { system = \"${system}\"; config.allowUnfree = true; };
            in (pkgs.callPackage ${self}/packages/antigravity-app { }).override {
              pin = { version = \"${version}\"; url = \"$1\"; sha512 = \"${pin.sha512}\"; };
            }"
        }
        for url in ${lib.escapeShellArgs badUrls}; do
          if nix-instantiate --eval --strict --store dummy:// --expr "$(badPinExpr "$url")" >out.txt 2>err.txt; then
            echo "a pin with the url $url evaluated" >&2
            failed=1
          else
            grep -qF -- ${lib.escapeShellArg acceptedPrefix} err.txt \
              || { echo "the refusal of $url does not name the accepted prefix: $(cat err.txt)" >&2; failed=1; }
          fi
        done

        [ "$failed" = 0 ] || fail "a bad pin URL was not refused properly"

        touch "$out"
      ''
  )
