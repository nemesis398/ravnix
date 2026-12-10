# ONLYOFFICE in the theme (packages/onlyoffice): the patch that the package
# runs at install, run here on a copy of the stock files (the editors' CSS,
# their v2 icon sprites and the start page), as the build sees them. It does
# not build the package: the patch is the part that is ravnix's, and the
# build would only add a 1.3 GB copy (the build itself is the package
# `onlyoffice`).
#
#   - In every editor's app.css each `.theme-night` and `.theme-icons-cls-mod2`
#     selector also names `.ravnix`, and none is left alone.
#   - No border radius but 0 is left in the editors or on the start page,
#     vendor-prefixed ones included; custom properties are left to their
#     users.
#   - No box-shadow with a blur is left; the `0 0 0 1px` frames stay.
#   - The theme's block ends every app.css, as `:root .ravnix.theme-type-dark`,
#     and carries the host's accent: teal gives teal.
#   - Every pixel of every v2 sprite, and every color literal of the
#     file-type icons and of the start page's inline SVG, is one of the
#     theme's colors afterwards, and the stock files are not (so the check
#     can fail).
#   - The tips' "New" badge is the accent, and the active sheet's and page's
#     tab (spreadsheet, diagram) is the 2 px accent marker.
#   - The start page keeps no blurred shadow either.
#   - A stock file that no longer holds what a step changes fails the patch
#     with the step's name, instead of drawing the stock theme.
{ pkgs, lib, ... }:
let
  stock = "${pkgs.onlyoffice-desktopeditors.passthru.derivation}/share/desktopeditors";
  mauve = pkgs.callPackage ../../packages/onlyoffice { };
  theme = import ../../lib/default-theme.nix { inherit lib; };
  tealTheme = theme // {
    roles = theme.roles // {
      accent = theme.palette.teal;
    };
  };
  teal = pkgs.callPackage ../../packages/onlyoffice { theme = tealTheme; };
  python = pkgs.python3.withPackages (p: [
    p.numpy
    p.pillow
  ]);
  apps = [
    "documenteditor"
    "spreadsheeteditor"
    "presentationeditor"
    "pdfeditor"
    "visioeditor"
  ];

  # The files the patch reads, copied from the stock package, in the layout
  # of $out.
  copy = ''
    mkdir -p out/share/desktopeditors
    cp ${stock}/index.html out/share/desktopeditors/
    for app in ${lib.concatStringsSep " " apps}; do
      d=editors/web-apps/apps/$app/main/resources
      mkdir -p out/share/desktopeditors/$d/css out/share/desktopeditors/$d/img
      cp ${stock}/$d/css/app.css out/share/desktopeditors/$d/css/
      cp -r ${stock}/$d/img/v2 out/share/desktopeditors/$d/img/
    done
    f=editors/web-apps/apps/common/main/resources/img/doc-formats
    mkdir -p out/share/desktopeditors/$f
    cp ${stock}/$f/*.svg out/share/desktopeditors/$f/
    chmod -R u+w out
  '';
  patchScript = p: pkgs.writeText "patch.sh" p.passthru.patch;
in
pkgs.runCommand "desktop-onlyoffice-package"
  {
    nativeBuildInputs = [
      pkgs.ripgrep
      pkgs.perl
    ];
  }
  ''
    failed=0
    fail() { printf 'FAIL: %s\n' "$*"; failed=1; }

    ${copy}
    stockIcons="$(cd ${stock} && find editors/web-apps/apps -path '*/resources/img/v2/icons*.png') $(cd ${stock} && find editors/web-apps/apps/common/main/resources/img/doc-formats -name '*.svg') index.html"
    out=$PWD/out bash ${patchScript mauve} > log 2>&1 || { cat log; fail "the patch failed on the stock files"; }
    root=out/share/desktopeditors

    for app in ${lib.concatStringsSep " " apps}; do
      css=$root/editors/web-apps/apps/$app/main/resources/css/app.css
      rg -q ':is\(\.theme-night,\.ravnix\)' "$css" || fail "$app: .ravnix does not join .theme-night"
      rg -q ':is\(\.theme-icons-cls-mod2,\.ravnix\)' "$css" || fail "$app: .ravnix does not join the v2 icons"
      left=$(perl -0777 -ne 'my $c = () = /(?<!:is\()\.theme-(?:night|icons-cls-mod2)(?![\w-])(?!,\.ravnix\))/g; print $c' "$css")
      [ "$left" = 0 ] || fail "$app: $left Night selectors without .ravnix"
      radii=$(rg -o '(?:^|[;{\s])(?:-[a-z]+-)?border(?:-[a-z]+)*-radius:[^;}]+' "$css" | rg -v ':0$' || true)
      [ -z "$radii" ] || fail "$app: radii left: $(echo "$radii" | sort -u | head -5)"
      blurred=$(rg -o 'box-shadow:[^;}]*' "$css" | rg '(^|,)\s*(inset\s+)?-?[\d.]+(px)?\s+-?[\d.]+(px)?\s+[1-9]' || true)
      [ -z "$blurred" ] || fail "$app: shadows left: $(echo "$blurred" | sort -u | head -3)"
      rg -q '0 0 0 1px' "$css" || fail "$app: the 1 px frames are gone"
      [ "$(tail -n 1 "$css")" = ${lib.escapeShellArg mauve.passthru.block} ] || fail "$app: app.css does not end with the theme's block"
      rg -q '\.tip-header span\{[^}]*${theme.roles.accent}' "$css" || fail "$app: the New badge is not the accent"
    done
    for app in spreadsheeteditor visioeditor; do
      rg -q 'box-shadow:0 2px 0 ${theme.roles.accent} inset' $root/editors/web-apps/apps/$app/main/resources/css/app.css \
        || fail "$app: the active tab's marker is not the 2 px accent"
    done
    blurred=$(rg -o 'box-shadow:[^;}]*' $root/index.html | rg '(^|,)\s*(inset\s+)?-?[\d.]+(px)?\s+-?[\d.]+(px)?\s+[1-9]' || true)
    [ -z "$blurred" ] || fail "start page: shadows left: $(echo "$blurred" | sort -u | head -3)"
    rg -q '\.format-label span\{color:${theme.roles.deepest}' $root/index.html || fail "start page: the tiles' label text is not Crust"
    radii=$(rg -o '(?:^|[;{\s])(?:-[a-z]+-)?border(?:-[a-z]+)*-radius:[^;}]+' $root/index.html | rg -v ':0$' || true)
    [ -z "$radii" ] || fail "start page: radii left: $(echo "$radii" | sort -u | head -5)"

    case ${lib.escapeShellArg mauve.passthru.block} in
      ':root .ravnix.theme-type-dark{'*'--border-control-focus:${theme.roles.accent};'*) ;;
      *) fail "the block does not set the focus frame to the accent" ;;
    esac
    case ${lib.escapeShellArg teal.passthru.block} in
      *'--border-control-focus:${theme.palette.teal};'*) ;;
      *) fail "with teal, the block's focus frame is not teal" ;;
    esac

    icons="$(find $root -path '*/resources/img/v2/icons*.png') $(find $root -path '*/doc-formats/*.svg') $root/index.html"
    ${python}/bin/python3 ${../../packages/onlyoffice/recolor.py} --check ${mauve.passthru.colors} $icons 2> check.log \
      || { rg -v 'not a PNG' check.log; fail "a recolored icon holds a color off the theme"; }
    (cd ${stock} && ${python}/bin/python3 ${../../packages/onlyoffice/recolor.py} --check ${mauve.passthru.colors} $stockIcons) 2>/dev/null \
      && fail "the stock icons pass the color check, so it checks nothing"

    # A stock file without what a step changes stops the patch, by name.
    rm -rf out && ${copy}
    printf '.btn{color:red}\n' > out/share/desktopeditors/editors/web-apps/apps/pdfeditor/main/resources/css/app.css
    if out=$PWD/out bash ${patchScript mauve} > log 2>&1; then
      fail "the patch passed an app.css without Night"
    else
      rg -q 'night: nothing to change in .*pdfeditor' log || { cat log; fail "the failure does not name the step and the file"; }
    fi

    [ "$failed" = 0 ] && touch $out || exit 1
  ''
