# ONLYOFFICE Desktop Editors in the ravnix theme: nixpkgs' package with its
# editors' CSS and icon sprites patched at install.
#
# Why a patch and not only the interface theme (modules/desktop/onlyoffice):
# ONLYOFFICE 9.4.0 hands a local theme to the editors but never applies one
# that is already selected at start (Common.UI.Themes.setTheme returns when
# the id equals window.uitheme.id), and when it does apply it, its rule
# `:root .ravnix` has the specificity of app.css's
# `:root .theme-dark,:root .theme-type-dark` and stands before it, so every
# stock value wins. Seen on 2026-12-10 with CEF's remote debugging. The window
# and the start page take the theme file as they should.
#
# What the patch does to each editor's app.css (word, cell, slide, pdf, visio):
#
#   1. `.ravnix` joins the Night theme: every `.theme-night` and
#      `.theme-icons-cls-mod2` selector becomes `:is(.theme-night,.ravnix)`
#      and `:is(.theme-icons-cls-mod2,.ravnix)`. So the editors draw the
#      modern layout and the two-tone v2 icons, as Night does, and take
#      Night's values for everything the theme does not set.
#   2. Every border radius is 0, vendor-prefixed ones included.
#   3. Every box-shadow with a blur is none, vendor-prefixed ones included;
#      a shadow with no blur and no offset (`0 0 0 1px`) is a frame and
#      stays.
#   4. The tips' "New" badge, ONLYOFFICE's blue as a literal, is the accent.
#   5. The theme's variables (theme.nix) are appended as
#      `:root .ravnix.theme-type-dark{...}`, whose (0,3,0) beats every stock
#      theme block whatever the order. The body carries both classes when the
#      ravnix theme is selected.
#
# The start page (index.html) takes steps 2 and 3, and the text of its
# tiles' labels is Crust. recolor.py moves the
# icons that carry colors of their own onto the theme: the PNG sprites of the
# v2 set (glyph Text, highlight the accent), and the file-type icons and the
# start page's tiles (each document kind in its Catppuccin hue on a dark
# page). The toolbar's SVG icons are drawn with the icon-* variables of
# step 5.
#
# Each step counts what it changed and fails the build on 0, so an
# ONLYOFFICE update that renames a selector stops here instead of drawing the
# stock theme (tests/desktop/onlyoffice-package.nix).
#
# nixpkgs wraps the unpacked .deb (a stdenv.mkDerivation in a `let`) in a
# buildFHSEnv, and exposes no argument for the inner package. The override
# hands the file a stdenv whose mkDerivation adds this patch to postInstall,
# so nixpkgs' wrapper, fonts and libraries stay as they are.
{
  lib,
  stdenv,
  callPackage,
  path,
  perl,
  python3,
  # { palette, roles, font } of config.ravnix.theme; null is the theme
  # module's own default (Mocha, the Mauve accent).
  theme ? null,
}:
let
  inherit
    (import ../../lib/default-theme.nix { inherit lib; } // (if theme == null then { } else theme))
    palette
    roles
    font
    ;
  uiTheme = import ./theme.nix { inherit palette roles font; };

  block = ":root .ravnix.theme-type-dark{${
    lib.concatStringsSep ";" (lib.mapAttrsToList (k: v: "--${k}:${v}") uiTheme.colors)
  }}";
  colors = builtins.toFile "onlyoffice-icon-colors.json" (
    builtins.toJSON {
      inherit (roles)
        text
        secondary
        canvas
        label
        accent
        wash
        muted
        ;
      inherit (palette)
        red
        peach
        yellow
        green
        teal
        blue
        lavender
        pink
        ;
    }
  );
  python = python3.withPackages (p: [
    p.numpy
    p.pillow
  ]);

  # Run in $out/share/desktopeditors after nixpkgs' installPhase.
  patch = ''
    (
      set -eu
      cd "$out/share/desktopeditors"
      # FILE, a Perl substitution that counts its changes in $n, a label. The
      # file is edited in place (-i writes `print` to the file); END prints
      # the count to the real stdout.
      count() {
        n=$(${lib.getExe perl} -0777 -i -pe 'BEGIN { our $n = 0 } '"$2"'; END { print STDOUT $n }' "$1")
        [ "$n" -gt 0 ] || { echo "onlyoffice theme: $3: nothing to change in $1" >&2; exit 1; }
        echo "onlyoffice theme: $3: $n in $1"
      }
      night='s/\.theme-night(?![\w-])/$n++; ":is(.theme-night,.ravnix)"/ge'
      mod2='s/\.theme-icons-cls-mod2(?![\w-])/$n++; ":is(.theme-icons-cls-mod2,.ravnix)"/ge'
      radius='s/(?<![\w-])((?:-[a-z]+-)?border(?:-[a-z]+)*-radius):(?!0[;}])[^;}]+/$n++; "$1:0"/ge'
      # The tips' "New" badge is ONLYOFFICE's blue as a literal, not a
      # variable: it becomes the accent (a badge marks place).
      badge='BEGIN { our $blue = sprintf("#%02x%02x%02x", 74, 135, 231) } s/\Q$blue\E(?![0-9a-f])/$n++; "${roles.accent}"/gie'
      shadow='s/(?<![\w-])((?:-[a-z]+-)?box-shadow):([^;}]*)/my ($p, $v) = ($1, $2); ($v =~ m{(?:^|,)\s*(?:inset\s+)?-?[\d.]+(?:px)?\s+-?[\d.]+(?:px)?\s+[1-9][\d.]*px}) ? do { $n++; "$p:none" } : "$p:$v"/ge'
      for app in documenteditor spreadsheeteditor presentationeditor pdfeditor visioeditor; do
        css=editors/web-apps/apps/$app/main/resources/css/app.css
        count "$css" "$night" night
        count "$css" "$mod2" mod2
        count "$css" "$radius" radius
        count "$css" "$shadow" shadow
        count "$css" "$badge" badge
        printf '\n%s\n' ${lib.escapeShellArg block} >> "$css"
      done
      # The tiles' labels are a hue fill (recolor.py), and text on a fill is
      # Crust.
      label='s/(\.format-label span\{color:)var\(--text-contrast-background\)/$n++; "$1${roles.deepest}"/ge'
      count index.html "$label" label
      count index.html "$radius" radius
      count index.html "$shadow" shadow
      sprites=$(find editors/web-apps/apps -path '*/resources/img/v2/icons*.png')
      formats=$(find editors/web-apps/apps/common/main/resources/img/doc-formats -name '*.svg')
      [ -n "$sprites" ] || { echo "onlyoffice theme: no v2 sprites" >&2; exit 1; }
      [ -n "$formats" ] || { echo "onlyoffice theme: no file-type icons" >&2; exit 1; }
      ${python}/bin/python3 ${./recolor.py} ${colors} $sprites $formats index.html
    )
  '';

  themedStdenv = stdenv // {
    mkDerivation =
      args:
      stdenv.mkDerivation (
        args
        // {
          postInstall = (args.postInstall or "") + patch;
        }
      );
  };
in
(callPackage "${path}/pkgs/by-name/on/onlyoffice-desktopeditors/package.nix" {
  stdenv = themedStdenv;
}).overrideAttrs
  (old: {
    passthru = (old.passthru or { }) // {
      inherit
        block
        colors
        patch
        uiTheme
        ;
    };
  })
