# ONLYOFFICE Desktop Editors in the ravnix theme: nixpkgs' package with its
# editors' CSS and icon sprites patched at install.
#
# Why a patch and not only the interface theme (modules/desktop/onlyoffice):
# ONLYOFFICE (9.4.0, and 10.0.0 still) hands a local theme to the editors
# but never applies one that is already selected at start
# (Common.UI.Themes.setTheme returns when
# the id equals window.uitheme.id), and when it does apply it, its rule
# `:root .ravnix` has the specificity of app.css's
# `:root .theme-dark,:root .theme-type-dark` and stands before it, so every
# stock value wins. Seen on 2026-12-10 with CEF's remote debugging, and read
# again in 10.0.0's common/main/lib/controller/Themes.js. The window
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
#   4. The tips' "New" badge, ONLYOFFICE's blue as a literal, is the accent,
#      and the active sheet's or page's tab (spreadsheet, diagram) gets the
#      2 px accent marker instead of a 4 px bar in a stock color.
#   5. The theme's variables (theme.nix) are appended as
#      `:root .ravnix.theme-type-dark{...}`, whose (0,3,0) beats every stock
#      theme block whatever the order. The body carries both classes when the
#      ravnix theme is selected.
#
# The dark document mode (the View tab's "Dark Document", in documents,
# spreadsheets and PDFs) is the default: a profile that never switched it
# opens dark, local theme or not. ONLYOFFICE draws that mode in fixed greys in its SDK
# (editors/sdkjs/*/sdk-all*.js, minified): the page {58,58,58} with a
# grey outline, every document color with its lightness turned around,
# and every scrollbar color as one grey level, the red channel of the
# theme's value. dark.js, put at the top of each SDK file with the theme's
# colors, maps them back: the page is Base outlined in Surface2, neutral
# content runs from Base (white) to Text (black), a hue stays ONLYOFFICE's,
# a PDF page gets the outline its view never draws, the style gallery's
# previews go through the dark colors pixel by pixel, the spreadsheet's
# active-cell frame is the accent,
# and a scrollbar's grey level is the neutral it came from. The patterns
# match the code's shape, not its minified names.
#
# The start page (index.html) takes steps 2 and 3. Text on a fill is Crust:
# the tiles' labels, the accent button ("Open file", "Apply") and the "Beta"
# badge. The labels of its left bar are 12 px, not 10 px. 10.0.0
# keeps a list of the stock themes there and takes one that is not in it for a
# light one: ravnix joins the list. The window of the AI tools (addon.html, new
# in 10.0.0) has the same list and does not read local themes at all, so it
# gets steps 2 and 5 as well. The templates stay as they are, in ONLYOFFICE's
# dark grey: they are a page from its web server. The user's own templates,
# which 10.0.0 collects but shows nowhere, get a row below "Create new"
# (templates.js and templates.css). recolor.py moves the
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
# so nixpkgs' wrapper, fonts and libraries stay as they are. An assert stops
# the evaluation when the patch does not reach the inner package, should
# nixpkgs build it some other way.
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
  # Packages with fonts for the documents (nixpkgs' own argument).
  # ONLYOFFICE reads none of the system's.
  extraFontPackages ? [ ],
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
  focusRing = ":focus-visible{outline-color:var(--border-control-focus)}";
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
        flamingo
        rosewater
        ;
    }
  );
  color = import ../../modules/theme/color.nix { inherit lib; };
  # What dark.js needs, as 0-255 triples: the dark page, the ink on it, and
  # the palette's neutrals, whose red channels the scroll code keeps.
  darkColors = builtins.toJSON {
    page = color.channels roles.canvas;
    ink = color.channels roles.text;
    outline = color.channels roles.line;
    accent = color.channels roles.accent;
    neutrals = map (n: color.channels palette.${n}) [
      "crust"
      "mantle"
      "base"
      "surface0"
      "surface1"
      "surface2"
      "overlay0"
      "overlay1"
      "overlay2"
      "subtext0"
      "subtext1"
      "text"
    ];
  };
  helper = builtins.toFile "onlyoffice-dark.js" (
    "window.ravnixColors=${darkColors};\n" + builtins.readFile ./dark.js
  );
  page = color.channels roles.canvas;
  python = python3.withPackages (p: [
    p.numpy
    p.pillow
  ]);

  # Run in $out/share/desktopeditors after nixpkgs' installPhase. The first
  # line is the mark the assert below looks for.
  mark = "# ravnix: the ONLYOFFICE theme patch";
  patch = ''
    ${mark}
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
      # The active sheet's and page's tab is marked by a 4 px inset bar in a
      # stock color (spreadsheet and diagram editors only): the 2 px marker
      # in the accent.
      marker='s/box-shadow:0 4px 0 #[0-9a-fA-F]{6} inset/$n++; "box-shadow:0 2px 0 ${roles.accent} inset"/ge'
      count editors/web-apps/apps/spreadsheeteditor/main/resources/css/app.css "$marker" marker
      count editors/web-apps/apps/visioeditor/main/resources/css/app.css "$marker" marker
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
      for html in index.html addon.html; do
        types='s/("theme-night":\{type:"dark"\})\}/$n++; "$1,\"${uiTheme.id}\":{type:\"${uiTheme.type}\"}}"/ge'
        count $html "$types" types
        beta='s/(beta-?badge\{)color:#[0-9a-f]{6};background:#[0-9a-f]{6}/$n++; "$1color:${roles.deepest};background:${roles.accent}"/gie'
        count $html "$beta" beta
      done
      accent='s/(\{color:)var\(--text-contrast-background\)(;background-color:var\(--background-accent-button\))/$n++; "$1${roles.deepest}$2"/ge'
      count index.html "$accent" accent
      accent='s/(\{background:var\(--background-accent-button,#[0-9a-f]{6}\);color:)#f{3}/$n++; "$1${roles.deepest}"/gie'
      count addon.html "$accent" accent
      # The left bar: 10 px is too small to read, and the items are 62 px wide,
      # which 12 px needs more of ("Templates").
      bar='s/(\.tool-menu>\.menu-item:not\(\.separator\):not\(\.devider\) (?:a|\.menu-btn) span\{text-align:center;)font-size:10px;/$n++; "$1font-size:12px;"/ge'
      count index.html "$bar" bar
      width='s/(\.tool-menu>\.menu-item:not\(\.separator\):not\(\.devider\) (?:a|\.menu-btn)\{)width:62px;/$n++; "$1width:74px;"/ge'
      count index.html "$width" width
      # The bar's column, alone and beside the AI chat, is 8 px more.
      column='s/(\.shell(?:\.shell--chat-panel-side)?\{grid-template-columns:)(?:70px|calc\(62px \+ 8px\))/$n++; "''${1}82px"/ge'
      count index.html "$column" column
      # The browser's own focus ring, where a control has none, is orange. A
      # button does not inherit the page's font by itself. The styles come in
      # through the environment: the font's name is quoted.
      style='s/(<\/style>)/$n++; $ENV{pageStyle} . $1/ge'
      export pageStyle=${lib.escapeShellArg (focusRing + builtins.readFile ./templates.css)}
      count index.html "$style" style
      export pageScript=${lib.escapeShellArg (builtins.readFile ./templates.js)}
      script='s/(<\/body>)/$n++; "<script>\n" . $ENV{pageScript} . "<\/script>\n" . $1/ge'
      count index.html "$script" script
      export pageStyle=${lib.escapeShellArg "${block}button{font-family:inherit}${focusRing}"}
      count addon.html "$style" style
      count index.html "$radius" radius
      count index.html "$shadow" shadow
      count addon.html "$radius" radius
      # Dark documents by default: only a profile that switched them off
      # ("light") opens light.
      dark='s/(getItem\("content-theme"\))=="dark"/$n++; "$1!=\"light\""/ge'
      for html in editors/web-apps/apps/{document,spreadsheet,presentation,pdf,visio}editor/main/index.html \
        editors/web-apps/apps/spreadsheeteditor/main/index_internal.html; do
        count "$html" "$dark" dark
      done
      # At start each editor decides on the dark page by looking the theme up
      # in its list before it has put a local theme there, so with ravnix it
      # always starts light. It falls back to the theme it started with.
      # 10.0.0 loads this code unbundled, from the one Themes.js all editors
      # share (\x27 is a single quote, which the shell's quotes cannot hold),
      # so it reaches the presentation and diagram editors as well, whose
      # SDKs only store the flag.
      startdark='s/const\s+(\w+)\s*=\s*(\w+)\[(\w+)\]\s*&&\s*\2\[\3\]\.type\s*==\s*[\x27"]dark[\x27"]\s*&&\s*window\.uitheme\.iscontentdark/$n++; "const $1 = ($2\[$3\] ? $2\[$3\].type : window.uitheme.type) == \"dark\" && window.uitheme.iscontentdark"/ge'
      count editors/web-apps/apps/common/main/lib/controller/Themes.js "$startdark" startdark
      # The dark page: Base, outlined in Surface2 (the stock outline is
      # written as a pattern, so no hex stands here).
      pagefill='s/\{(\w+):58,(\w+):58,(\w+):58\}/$n++; "{$1:${toString (builtins.elemAt page 0)},$2:${toString (builtins.elemAt page 1)},$3:${toString (builtins.elemAt page 2)}}"/ge'
      outline='s/(this\.\w+\?)"#(?:61){3}"/$n++; "$1\"${roles.line}\""/gie'
      count editors/sdkjs/word/sdk-all-min.js "$pagefill" page
      count editors/sdkjs/word/sdk-all-min.js "$outline" outline
      # The PDF renderer takes the page color packed as 0xBBGGRR, but is
      # handed 0xRRGGBB, which only a grey survives: swap it.
      pdfpage='s/,void 0,(\w+)\.(\w+)<<16\|\1\.(\w+)<<8\|\1\.(\w+)\)/$n++; ",void 0,$1.$4<<16|$1.$3<<8|$1.$2)"/ge'
      count editors/sdkjs/word/sdk-all.js "$pdfpage" pdfpage
      # The PDF view draws its pages without an outline, so a Base page on
      # the Base workspace has no edge: next to the watermark's call, which
      # gets the page's rectangle, dark.js strokes one in Surface2.
      pdfoutline='s/(this\.(\w+)\.(\w+)&&\((\w+)=(\w+),\s*this\.(\w+)\((\w+)\)\?\s*\(\4\+=\((\w+)-(\w+)\)\/2,\s*this\.\2\.\3\.(\w+)\((\w+),\4,(\w+),\9,\8\)\):\s*this\.\2\.\3\.\10\(\11,\4,\12,\8,\9\)\))/$n++; "$1;window.ravnixPageOutline($11,$5,$12,$8,$9,this.$6($7))"/ge'
      count editors/sdkjs/word/sdk-all.js "$pdfoutline" pdfoutline
      # The style gallery's previews are drawn on white and turned into
      # images: on a dark document dark.js turns each preview's pixels
      # through the dark color function first.
      styleimage='s/(new AscCommon\.\w+\(\w+,AscCommon\.\w+\.\w+,\s*)this\.canvas\.toDataURL\("image\/png"\)/$n++; "$1window.ravnixStyleImage(this.canvas)"/ge'
      count editors/sdkjs/word/sdk-all.js "$styleimage" styleimage
      # Right after each definition, the dark mode's color function is
      # wrapped by dark.js: the one that turns lightness around, and the one
      # that turns near-black into near-white.
      content='s/(AscCommon\.(\w+)=function\(\w,\w,\w\)\{var \w=\{\},\w=\{\};[^}]{0,200}?255-\(197\/255\*[^}]{0,200}?return \w\})/$n++; "$1;AscCommon.$2=window.ravnixDarkContent(AscCommon.$2)"/ge'
      ink='s/(AscCommon\.(\w+)=function\((\w),(\w),(\w)\)\{return 10>\3&&10>\4&&10>\5\?\{[^}]*\}:\{[^}]*\}\})/$n++; "$1;AscCommon.$2=window.ravnixDarkInk(AscCommon.$2)"/ge'
      # The minified files are wrapped, at times between two of its tokens.
      shade='s/"rgb\("\s*\+\s*(\w+)\s*\+\s*","\s*\+\s*\1\s*\+\s*","\s*\+\s*\1\s*\+\s*"\)"/$n++; "window.ravnixShade($1)"/ge'
      for sdk in word cell slide visio; do
        count editors/sdkjs/$sdk/sdk-all.js "$content" content
        count editors/sdkjs/$sdk/sdk-all.js "$shade" shade
      done
      count editors/sdkjs/word/sdk-all.js "$ink" ink
      # A document can set a color for its pages. ONLYOFFICE draws it between
      # the two calls that mark a shape, and the dark mode leaves shapes as
      # they are: light text on a white page. Without the two calls the page
      # goes through the dark colors like the text on it. In the light mode
      # they stay, and in print. Which of the two it is says the graphics
      # object, in the flag its own dark colors look at: uitheme.iscontentdark
      # is the user's wish, and stays true under a light theme.
      darkflag=$(${lib.getExe perl} -0777 -ne 'print "$3\n" while /\{function \w\((\w),\w\)\{return function\(\w,\w,\w,\w\)\{var (\w)=\1\.([\w\$]+);\2&&0!==this\./g' editors/sdkjs/word/sdk-all.js)
      case $darkflag in
        "" | *[!A-Za-z0-9_]*) echo "onlyoffice: no single flag of the dark graphics found: '$darkflag'" >&2; exit 1 ;;
      esac
      export darkflag
      pagecolor='s/(\.prototype\.\w+=function\((\w),\w,\w,\w\)\{var (\w)=this\.\w+\(\);if\(\3&&\3\.isVisible\(\)\)\{var \w=\w\.\w+\(\),\w=\w\.\w+\(\);)(\2\.\w+\(\);)(\w=new AscCommon\.\w+;[^{}]{0,300}?\w\.\w+\(null\);)(\2\.\w+\(\))\}/$n++; "$1var ravnixDark=!0===$2.$ENV{darkflag};ravnixDark||$4$5ravnixDark||$6}"/ge'
      count editors/sdkjs/word/sdk-all.js "$pagecolor" pagecolor
      # The same function hands the color on for the veil over the header and
      # the footer, which is drawn as it is: the dark one in the dark mode.
      pageveil='s/(ravnixDark\|\|\w\.\w+\(\);\w=new AscCommon\.[^{}]{0,300}?\w\.\w+\()((\w)\.\w+,\3\.\w+,\3\.\w+)\)/$n++; "$1...(ravnixDark?Object.values(window.ravnixDarkColor($2)):[$2]))"/ge'
      count editors/sdkjs/word/sdk-all.js "$pageveil" pageveil
      # The spreadsheet's active-cell frame and the selected header's
      # underline are ONLYOFFICE's green: the accent (which the dark mode
      # leaves as it is, dark.js).
      cellframe='s/(this\.\w+=new \w+\()72,121,92\)/$n++; "''${1}${lib.concatMapStringsSep "," toString (color.channels roles.accent)})"/ge'
      count editors/sdkjs/cell/sdk-all.js "$cellframe" cellframe
      count editors/sdkjs/cell/sdk-all.js "$ink" ink
      for js in editors/sdkjs/{word,cell,slide,visio}/sdk-all{,-min}.js; do
        cat ${helper} "$js" > "$js.ravnix"
        mv "$js.ravnix" "$js"
      done
      sprites=$(find editors/web-apps/apps -path '*/resources/img/v2/icons*.png')
      formats=$(find editors/web-apps/apps/common/main/resources/img/doc-formats -name '*.svg')
      [ -n "$sprites" ] || { echo "onlyoffice theme: no v2 sprites" >&2; exit 1; }
      [ -n "$formats" ] || { echo "onlyoffice theme: no file-type icons" >&2; exit 1; }
      ${python}/bin/python3 ${./recolor.py} ${colors} $sprites $formats index.html
    )
  '';

  withPatch = attrs: attrs // { postInstall = (attrs.postInstall or "") + "\n" + patch; };
  themedStdenv = stdenv // {
    mkDerivation =
      args:
      stdenv.mkDerivation (
        if lib.isFunction args then finalAttrs: withPatch (args finalAttrs) else withPatch args
      );
  };
  themed = callPackage "${path}/pkgs/by-name/on/onlyoffice-desktopeditors/package.nix" {
    stdenv = themedStdenv;
    inherit extraFontPackages;
  };
in
# Should nixpkgs build the inner package with anything but stdenv.mkDerivation,
# the override would be ignored and the stock look would ship without a word.
assert lib.assertMsg (lib.hasInfix mark (themed.passthru.derivation.postInstall or ""))
  "packages/onlyoffice: the theme patch did not reach ONLYOFFICE's inner package; nixpkgs' package.nix changed how it builds it";
themed.overrideAttrs
  (old: {
    passthru = (old.passthru or { }) // {
      inherit
        block
        colors
        darkColors
        patch
        uiTheme
        ;
    };
  })
