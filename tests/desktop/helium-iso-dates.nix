# Helium's language and its dates (ravnix.apps.heliumLanguage and
# ravnix.apps.heliumIsoDates, packages/helium-iso-dates).
#
#   - With both options off, a host's Helium is the derivation it is without
#     them: no LANGUAGE, and the theme alone in --load-extension.
#   - With both on, the wrapper sets LANGUAGE and passes one --load-extension
#     that names the theme and the dates; each option also works alone.
#   - Run for real, headless: a page that leaves the locale to the browser
#     (none, an empty list, navigator.languages itself) gets 2026-12-13; every
#     locale it names, the browser's own included, the words, the numbers and
#     the look of the functions are as in the same browser without the extension
#     (helpers/helium-iso-dates.py has the values,
#     fixtures/helium-iso-dates/page.html the cases); a browser in a language
#     other than English is left alone; the theme still loads.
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
  heliumWith =
    apps:
    let
      host = inputs.nixpkgs.lib.nixosSystem {
        inherit system;
        modules = hostModules ++ [
          self.nixosModules.desktop
          { ravnix.apps = lib.mapAttrs (_: lib.mkForce) apps; }
        ];
      };
    in
    lib.findFirst (p: lib.getName p == "helium") null host.config.environment.systemPackages;
  accepts = language: (builtins.tryEval (heliumWith { heliumLanguage = language; }).drvPath).success;

  off = heliumWith { };
  explicitlyOff = heliumWith {
    heliumLanguage = null;
    heliumIsoDates = false;
  };
  # The package called without `language` and `isoDatesExtension`. Equal to
  # `off`, it shows that the options at their defaults pass nothing that changes
  # the derivation.
  before = self.packages.${system}.helium.override {
    inherit (off) devtoolsFrontend themeExtension;
  };
  both = heliumWith {
    heliumLanguage = "en_GB";
    heliumIsoDates = true;
  };
  language = heliumWith { heliumLanguage = "en_GB"; };
  datesAlone = self.packages.${system}.helium.override {
    isoDatesExtension = self.packages.${system}.helium-iso-dates;
  };
  theme = "${off.themeExtension}";
  dates = "${self.packages.${system}.helium-iso-dates}";
in
assert
  off.drvPath == before.drvPath && explicitlyOff.drvPath == before.drvPath
  || throw "with both options off, Helium is another derivation";
assert
  accepts "en_GB" && accepts "de" && accepts "es_419"
  || throw "ravnix.apps.heliumLanguage refuses a language";
assert
  !accepts "" && !accepts "en_GB.UTF-8" && !accepts "en-GB" && !accepts "en_GB' x"
  || throw "ravnix.apps.heliumLanguage takes what is no language";
pkgs.runCommand "desktop-helium-iso-dates"
  {
    nativeBuildInputs = [
      pkgs.gnugrep
      pkgs.python3
    ];
  }
  ''
    failed=0
    fail() { printf 'FAIL: %s\n' "$*"; failed=1; }
    extensions() { grep -o -- '--load-extension=[^ "]*' "$1/bin/helium" || true; }

    [ "$(extensions ${off})" = "--load-extension=${theme}" ] || fail "both off: $(extensions ${off})"
    ! grep -q LANGUAGE ${off}/bin/helium || fail "both off: the wrapper sets LANGUAGE"
    [ "$(extensions ${both})" = "--load-extension=${theme},${dates}" ] || fail "both on: $(extensions ${both})"
    grep -qx "export LANGUAGE='en_GB'" ${both}/bin/helium || fail "both on: the wrapper does not set LANGUAGE"
    [ "$(extensions ${language})" = "--load-extension=${theme}" ] || fail "the language alone: $(extensions ${language})"
    [ "$(extensions ${datesAlone})" = "--load-extension=${dates}" ] || fail "the dates alone: $(extensions ${datesAlone})"

    # The extension asks for nothing.
    python3 -I - ${dates}/manifest.json <<'EOF' || fail "the manifest asks for more than a content script"
    import json, sys
    m = json.load(open(sys.argv[1]))
    sys.exit(m.keys() != {"manifest_version", "name", "description", "version", "content_scripts"})
    EOF

    python3 -I ${./helpers/helium-iso-dates.py} ${./fixtures/helium-iso-dates/page.html} \
      ${both} ${language} ${datesAlone} || failed=1

    # The theme is still the profile's, with a second extension beside it.
    export HOME=$TMPDIR/home XDG_CONFIG_HOME=$TMPDIR/config
    mkdir -p "$HOME" "$XDG_CONFIG_HOME"
    ${both}/bin/helium --headless=new --no-sandbox --disable-gpu --virtual-time-budget=5000 \
      --user-data-dir="$TMPDIR/profile" --dump-dom about:blank >/dev/null 2>&1 || true
    grep -qF '"pack":"${theme}"' "$TMPDIR/profile/Default/Preferences" \
      || fail "with the dates beside it, the theme does not load"

    [ "$failed" = 0 ] && touch $out || exit 1
  ''
