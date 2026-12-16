# antigravity-app (packages/antigravity-app): the desktop App's .deb builds,
# its Electron binary and language server have their ELF interpreter in the
# store, the version in the packaged app.asar's package.json is the pin's, the
# desktop entry's Exec points into the package, the deb's package-type marker
# is gone, and a pin with a URL outside the accepted prefix is refused at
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
    "https://example.invalid/antigravity-app/${version}/linux-x64/Antigravity.deb"
    "${acceptedPrefix}../other-bucket/Antigravity.deb"
    "${acceptedPrefix}antigravity-app/./x/Antigravity.deb"
    "${acceptedPrefix}antigravity-app/x%2F..%2Fy.deb"
    "${acceptedPrefix}"
  ];
in
pkgs.runCommand "packages-antigravity-app"
  {
    nativeBuildInputs = [
      pkgs.asar
      pkgs.coreutils
      pkgs.desktop-file-utils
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
        test -x "$package/lib/antigravity-app/antigravity" || fail "lib/antigravity-app/antigravity is missing or not executable"
        test -x "$package/lib/antigravity-app/resources/bin/language_server" \
          || fail "resources/bin/language_server is missing or not executable"

        # The .deb's package-type marker is deleted so electron-updater stays
        # on its inert AppImage path.
        test ! -e "$package/lib/antigravity-app/resources/package-type" \
          || fail "resources/package-type is still in the tree"

        # Every ELF with an interpreter runs from the store's loader.
        for elf in \
          "$package/lib/antigravity-app/antigravity" \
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
