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
#   - The start page and the AI tools' window know ravnix as a dark theme,
#     have Crust on the accent (the button, the "Beta" badge), and the AI
#     tools' window carries the theme's block. The labels of the start page's
#     left bar are 12 px in items wide enough for them. The focus ring is the
#     accent in both, and their scripts still parse.
#   - The row of the user's own templates (templates.js) stands at the end of
#     the start page. On a stand-in page it shows the files by name without
#     the ending, no lock file, no hidden file and no text file, and no row
#     without files;
#     a click opens the file; a name with # and % gives a whole address; and
#     the row comes back after the page was left.
#   - Documents, spreadsheets and PDFs open in the dark document mode unless
#     it was switched off: no editor's page asks for "dark" any more, and the
#     start check no longer needs the theme in the editor's list.
#   - The dark page is Base, outlined in Surface2, in the word SDK; the PDF
#     renderer gets it in its own channel order, and a PDF page gets the
#     outline its view does not draw; the style gallery's previews go
#     through the dark colors pixel by pixel, and are drawn again when the
#     document's mode changes; a page with a color of its own goes through
#     the dark colors too; the spreadsheet's active-cell frame is the
#     accent, which the dark colors leave as it is.
#   - Every SDK file carries the helper (dark.js) before its own code, wraps
#     the dark mode's color functions with it, and has no scroll color built
#     from one grey level; each patched file still parses.
#   - The helper itself: a grey level gives back its neutral, white on the
#     dark page is Base and black is Text, a hue is left to ONLYOFFICE.
#   - A stock file that no longer holds what a step changes fails the patch
#     with the step's name, instead of drawing the stock theme.
{ pkgs, lib, ... }:
let
  color = import ../../modules/theme/color.nix { inherit lib; };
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
  sdks = [
    "word"
    "cell"
    "slide"
    "visio"
  ];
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
    cp ${stock}/index.html ${stock}/addon.html out/share/desktopeditors/
    for app in ${lib.concatStringsSep " " apps}; do
      d=editors/web-apps/apps/$app/main/resources
      mkdir -p out/share/desktopeditors/$d/css out/share/desktopeditors/$d/img
      cp ${stock}/$d/css/app.css out/share/desktopeditors/$d/css/
      cp -r ${stock}/$d/img/v2 out/share/desktopeditors/$d/img/
    done
    for app in ${lib.concatStringsSep " " apps}; do
      cp ${stock}/editors/web-apps/apps/$app/main/index*.html out/share/desktopeditors/editors/web-apps/apps/$app/main/
    done
    c=editors/web-apps/apps/common/main/lib/controller
    mkdir -p out/share/desktopeditors/$c
    cp ${stock}/$c/Themes.js out/share/desktopeditors/$c/
    for sdk in ${lib.concatStringsSep " " sdks}; do
      mkdir -p out/share/desktopeditors/editors/sdkjs/$sdk
      cp ${stock}/editors/sdkjs/$sdk/sdk-all.js ${stock}/editors/sdkjs/$sdk/sdk-all-min.js out/share/desktopeditors/editors/sdkjs/$sdk/
    done
    f=editors/web-apps/apps/common/main/resources/img/doc-formats
    mkdir -p out/share/desktopeditors/$f
    cp ${stock}/$f/*.svg out/share/desktopeditors/$f/
    chmod -R u+w out
  '';
  patchScript = p: pkgs.writeText "patch.sh" p.passthru.patch;
  base = color.channels theme.roles.canvas;
  baseR = toString (builtins.elemAt base 0);
  baseG = toString (builtins.elemAt base 1);
  baseB = toString (builtins.elemAt base 2);
  # dark.js on its own, with the colors the package hands it, against the
  # theme's values.
  helperCheck = pkgs.writeText "helper-check.js" ''
    globalThis.window = globalThis;
    window.ravnixColors = ${mauve.passthru.darkColors};
    require("${../../packages/onlyoffice/dark.js}");
    const page = ${builtins.toJSON base};
    const ink = ${builtins.toJSON (color.channels theme.roles.text)};
    const accent = ${builtins.toJSON (color.channels theme.roles.accent)};
    const eq = (a, b) => JSON.stringify(a) === JSON.stringify(b);
    const stock = (r, g, b) => ({ x: 255 - r, y: 255 - g, z: 255 - b });
    const dark = window.ravnixDarkContent(stock);
    const black = window.ravnixDarkInk(stock);
    const n = window.ravnixColors.neutrals;
    const checks = {
      "white is Base": eq(Object.values(dark(255, 255, 255)), page),
      "black is Text": eq(Object.values(dark(0, 0, 0)), ink),
      "the keys stay the SDK's": eq(Object.keys(dark(0, 0, 0)), ["x", "y", "z"]),
      "a hue is ONLYOFFICE's": eq(dark(255, 0, 0), stock(255, 0, 0)),
      "the accent stays": eq(Object.values(dark(...accent)), accent),
      "near-black is Text": eq(Object.values(black(3, 0, 5)), ink),
      "a grey is left alone": eq(black(50, 50, 50), stock(50, 50, 50)),
      "every neutral comes back": n.every((c) => window.ravnixShade(c[0]) === "rgb(" + c.join(",") + ")"),
      "the red channels differ": new Set(n.map((c) => c[0])).size === n.length,
      "above Text is Text": window.ravnixShade(255) === "rgb(" + ink.join(",") + ")",
      "the outline is Surface2": eq(window.ravnixColors.outline, ${builtins.toJSON (color.channels theme.roles.line)}),
      "the gallery's previews": (() => {
        // A 2-pixel canvas: white and black. The dark color function is the
        // wrapped stock one from above (dark), kept as ravnixDarkColor.
        const make = () => {
          const data = [255, 255, 255, 255, 0, 0, 0, 255];
          return { data, width: 2, height: 1,
            getContext: () => ({ getImageData: () => ({ data }), putImageData() {} }),
            toDataURL: () => "png:" + data.join(",") };
        };
        window.uitheme = { iscontentdark: false, type: "dark" };
        const light = window.ravnixStyleImage(make());
        window.uitheme = { iscontentdark: true, type: "dark" };
        const darkImg = window.ravnixStyleImage(make());
        return window.ravnixDarkColor === dark
          && light === "png:255,255,255,255,0,0,0,255"
          && darkImg === "png:" + page.join(",") + ",255," + ink.join(",") + ",255";
      })(),
      "the gallery is built again on a switch": (() => {
        let handler = null, built = 0;
        window.Common = { NotificationCenter: { on: (e, f) => { if (e === "contenttheme:dark") handler = f; } } };
        window.Asc = { editor: { GenerateStyles: () => built++ } };
        // The listener is set on the first call after Common exists.
        window.uitheme = { iscontentdark: false, type: "dark" };
        window.ravnixStyleImage({ toDataURL: () => "" });
        handler && handler();
        return built === 1;
      })(),
      "a turned page's outline": (() => {
        const calls = [];
        const ctx = { save() {}, restore() {}, strokeRect: (...a) => calls.push(a) };
        window.ravnixPageOutline(ctx, 10, 20, 100, 50, true);
        window.ravnixPageOutline(ctx, 10, 20, 100, 50, false);
        return eq(calls[0].slice(2), calls[1].slice(2).reverse()) && calls[0][0] === calls[1][0] + 25;
      })(),
    };
    const bad = Object.keys(checks).filter((k) => !checks[k]);
    if (bad.length) { console.error("helper: " + bad.join("; ")); process.exit(1); }
  '';
  # templates.js against a page of a few stand-in elements.
  templatesCheck = pkgs.writeText "templates-check.js" ''
    class El {
      constructor(tag) { this.tag = tag; this.kids = []; this.on = {}; this.parentElement = null; this.className = ""; }
      append(...k) { for (const e of k) { e.parentElement = this; this.kids.push(e); } }
      after(e) { const k = this.parentElement.kids; e.parentElement = this.parentElement; k.splice(k.indexOf(this) + 1, 0, e); }
      remove() { const k = this.parentElement.kids; k.splice(k.indexOf(this), 1); }
      addEventListener(name, f) { this.on[name] = f; }
      find(c) { return this.className === c ? this : this.kids.map((k) => k.find(c)).find(Boolean) || null; }
      querySelector(s) { return this.kids.find((k) => "." + k.className === s.replace(":scope > ", "")) || null; }
    }
    const home = () => { const h = new El("div"); h.className = "home-page";
      const c = new El("section"); c.className = "new-doc-section"; h.append(c); return h; };
    let page = null, mutated = null;
    const opened = [], asked = [];
    globalThis.window = globalThis;
    globalThis.location = { search: "?waitingloader=yes&lang=de-DE" };
    globalThis.document = { body: {}, createElement: (t) => new El(t),
      querySelector: (s) => s === ".home-page > .new-doc-section" && page ? page.kids[0] : null };
    globalThis.MutationObserver = class { constructor(f) { mutated = f; } observe() {} };
    window.AscDesktopEditor = { LocalFileTemplates: (l) => asked.push(l), openTemplate: (...a) => opened.push(a) };
    require("${../../packages/onlyoffice/templates.js}");
    const row = () => page && page.find("ravnix-templates");
    const tiles = () => row().kids[1].kids;
    const bad = [];
    const is = (what, ok) => ok || bad.push(what);
    is("does not ask before the page stands", asked.length === 0);
    // The page's own code starts after the script and sets the same name.
    let theirs = 0;
    window.onaddtemplates = () => theirs++;
    page = home(); mutated(); mutated();
    is("asks once, in the program's language", asked.join() === "de-DE");
    window.onaddtemplates([]);
    is("no row without files", !row());
    window.onaddtemplates(null);
    is("no row for no list", !row());
    const list = [
      { path: "/t/b #1 50%.docx", name: "b #1 50%.docx", icon: "/c/b #1 50%.docx.jpg" },
      { path: "/t/~$a.docx", name: "~$a.docx", icon: "" },
      { path: "/t/.hidden.docx", name: ".hidden.docx", icon: "" },
      { path: "/t/empty.md", name: "empty.md", icon: "" },
      { path: "/t/a.v2.xltx", name: "a.v2.xltx", icon: "" },
      // As the program writes them: the values are XML.
      { path: "/t/Q&amp;A Alice&apos;s &amp;lt;.docx", name: "Q&amp;A Alice&apos;s &amp;lt;.docx", icon: "/c/Q&amp;A.jpg" },
    ];
    window.onaddtemplates(list);
    window.onaddtemplates(list);
    is("one row after two answers", page.kids.filter((k) => k.className === "ravnix-templates").length === 1);
    is("the row stands below Create new", page.kids[1] === row());
    is("the German heading", row().kids[0].textContent === "Meine Vorlagen");
    is("names, sorted, only office files", tiles().map((t) => t.title).join("|") === "a.v2|b #1 50%|Q&A Alice's &lt;");
    is("no picture without a preview", tiles()[0].kids[0].kids.length === 0);
    is("a whole address", tiles()[1].kids[0].kids[0].src === "onlyoffice://plugin//c/b%20%231%2050%25.docx.jpg");
    is("the page's own function is still called", theirs === 4);
    tiles()[1].on.click();
    is("a click opens the file", JSON.stringify(opened) === JSON.stringify([["/t/b #1 50%.docx", "b #1 50%"]]));
    is("an address from XML", tiles()[2].kids[0].kids[0].src === "onlyoffice://plugin//c/Q%26A.jpg");
    tiles()[2].on.click();
    is("a path from XML", JSON.stringify(opened[1]) === JSON.stringify(["/t/Q&A Alice's &lt;.docx", "Q&A Alice's &lt;"]));
    page = null; mutated(); page = home(); mutated();
    is("the row comes back", tiles().length === 3);
    const kept = row(); mutated();
    is("and is left alone while it is there", row() === kept);
    if (bad.length) { console.error("templates: " + bad.join("; ")); process.exit(1); }
  '';

  # The function that draws a page in the document's own color, taken out of
  # the patched file and run against a graphics object that writes down its
  # calls. The name of the dark mode's flag comes from the API's setter, not
  # from where the package reads it.
  pageColorCheck = pkgs.writeText "page-color.js" ''
    const { readFileSync } = require("fs");
    const all = readFileSync(process.argv[2] + "/sdk-all.js", "utf8");
    const min = readFileSync(process.argv[2] + "/sdk-all-min.js", "utf8");
    const setter = min.match(/prototype\.asc_setContentDarkMode=\w\.prototype\.([\w$]+);/)[1];
    const flag = min.match(new RegExp("prototype\\." + setter.replace(/\$/g, "\\$") + "=function\\((\\w)\\)\\{this\\.(\\w+)!==\\1&&"))[2];
    const at = all.indexOf("var ravnixDark="), from = all.lastIndexOf("=function(", at) + 1;
    if (at < 0) { console.error("page color: the patch is not in the file"); process.exit(1); }
    let to = all.indexOf("{", from), depth = 0;
    do { depth += { "{": 1, "}": -1 }[all[to++]] || 0; } while (depth);
    const source = all.slice(from, to);
    // Anything asked of these is a function, and what it returns is a white
    // color, whose channels are 255 whatever they are called.
    const white = new Proxy({}, { get: () => 255 });
    const any = () => new Proxy({}, { get: () => () => white });
    globalThis.window = globalThis;
    window.ravnixDarkColor = (r, g, b) => ({ x: r - 1, y: g - 2, z: b - 3 });
    globalThis.AscCommon = new Proxy({}, { get: () => function () { return any(); } });
    globalThis.AscFormat = AscCommon;
    const draw = (dark) => {
      const calls = [];
      const graphics = new Proxy({}, { get: (_, k) => k === flag ? dark : (...a) => { calls.push(a.join()); } });
      const self = new Proxy({}, { get: () => () => any() });
      (0, eval)("(" + source + ")").call(self, graphics, any(), 1, 1);
      return calls.join("|");
    };
    const bad = [];
    const is = (what, got, want) => got === want || bad.push(what + ": " + got);
    // The wish for a dark document, under a light theme.
    window.uitheme = { iscontentdark: true, type: "light" };
    is("light", draw(false), "|255,255,255|");
    is("print", draw(undefined), "|255,255,255|");
    is("dark", draw(true), "254,253,252");
    if (bad.length) { console.error("page color: " + bad.join("; ")); process.exit(1); }
  '';
in
pkgs.runCommand "desktop-onlyoffice-package"
  {
    nativeBuildInputs = [
      pkgs.ripgrep
      pkgs.perl
      pkgs.nodejs
    ];
  }
  ''
    failed=0
    fail() { printf 'FAIL: %s\n' "$*"; failed=1; }

    ${copy}
    stockIcons="$(cd ${stock} && find editors/web-apps/apps -path '*/resources/img/v2/icons*.png') $(cd ${stock} && find editors/web-apps/apps/common/main/resources/img/doc-formats -name '*.svg') index.html"
    # With the commands of a plain build only: the package's has no perl.
    PATH=${lib.makeBinPath pkgs.stdenv.initialPath} out=$PWD/out bash ${patchScript mauve} > log 2>&1 || { cat log; fail "the patch failed on the stock files"; }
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
    for html in index.html addon.html; do
      perl -0777 -ne 'print $1 if /<script type="module">(.*?)<\/script>/s' $root/$html > check.mjs
      [ -s check.mjs ] && node --check check.mjs || fail "$html: the script does not parse after the patch"
    done
    blurred=$(rg -oI 'box-shadow:[^;}]*' $root/index.html $root/addon.html | rg '(^|,)\s*(inset\s+)?-?[\d.]+(px)?\s+-?[\d.]+(px)?\s+[1-9]' || true)
    [ -z "$blurred" ] || fail "start page or AI tools: shadows left: $(echo "$blurred" | sort -u | head -3)"
    rg -q '\.format-label span\{color:${theme.roles.deepest}' $root/index.html || fail "start page: the tiles' label text is not Crust"
    for html in index.html addon.html; do
      radii=$(rg -o '(?:^|[;{\s])(?:-[a-z]+-)?border(?:-[a-z]+)*-radius:[^;}]+' $root/$html | rg -v ':0$' || true)
      [ -z "$radii" ] || fail "$html: radii left: $(echo "$radii" | sort -u | head -5)"
      rg -qF '"theme-night":{type:"dark"},"ravnix":{type:"dark"}}' $root/$html || fail "$html: ravnix is not in the list of themes"
      rg -qi 'beta-?badge\{color:${theme.roles.deepest};background:${theme.roles.accent}' $root/$html || fail "$html: the Beta badge is not Crust on the accent"
    done
    rg -qF '{color:${theme.roles.deepest};background-color:var(--background-accent-button)}' $root/index.html || fail "start page: the accent button's text is not Crust"
    [ "$(rg -oP 'var\(--background-accent-button,#[0-9a-f]{6}\);color:\K#\w+' $root/addon.html | sort -u)" = '${theme.roles.deepest}' ] || fail "addon.html: the accent button's text is not Crust"
    bar=$(rg -oP '\.tool-menu>[^{}]* (a|\.menu-btn) span\{\K[^}]*' $root/index.html)
    [ "$(echo "$bar" | rg -c 'font-size:12px')" = 2 ] || fail "start page: the left bar's labels are not 12 px: $bar"
    [ "$(rg -oP '\.tool-menu>[^{}]*\{width:74px;' $root/index.html | wc -l)" = 2 ] || fail "start page: the left bar's items are not wider"
    [ "$(rg -oP '\.shell[^{}]*\{grid-template-columns:\K[^ ;]*' $root/index.html | sort -u)" = 82px ] || fail "start page: the left bar's column does not hold its items"
    [ "$(rg -oF ':focus-visible{outline-color:var(--border-control-focus)}.ravnix-templates{' $root/index.html | wc -l)" = 1 ] || fail "start page: the focus ring is the browser's"
    [ "$(rg -oF ${lib.escapeShellArg "${mauve.passthru.block}button{font-family:inherit}:focus-visible{outline-color:var(--border-control-focus)}</style>"} $root/addon.html | wc -l)" = 1 ] || fail "addon.html: the theme's block does not end its style, once"

    # Dark documents by default, in the theme's colors.
    for app in documenteditor spreadsheeteditor pdfeditor; do
      html=$root/editors/web-apps/apps/$app/main/index.html
      rg -qF 'getItem("content-theme")!="light"' "$html" || fail "$app: the dark document mode is not the default"
    done
    # The editors share one Themes.js (10.0.0 ships it unbundled).
    js=$root/editors/web-apps/apps/common/main/lib/controller/Themes.js
    rg -qF ': window.uitheme.type) == "dark" && window.uitheme.iscontentdark' "$js" || fail "Themes.js: at start the dark page still needs the theme in the list"
    rg -qP 'const\s+\w+\s*=\s*\w+\[\w+\]\s*&&\s*\w+\[\w+\]\.type\s*==\s*[\x27"]dark[\x27"]\s*&&\s*window\.uitheme\.iscontentdark' "$js" && fail "Themes.js: the stock start check is left"
    left=$(rg -lF 'getItem("content-theme")=="dark"' $root/editors/web-apps/apps || true)
    [ -z "$left" ] || fail "pages still light by default: $left"
    word=$root/editors/sdkjs/word/sdk-all-min.js
    rg -qP '\{\w+:${baseR},\w+:${baseG},\w+:${baseB}\}' "$word" || fail "word: the dark page is not Base"
    rg -qP '\{\w+:58,\w+:58,\w+:58\}' "$word" && fail "word: the stock dark page is left"
    rg -qP 'this\.\w+\?"${theme.roles.line}"' "$word" || fail "word: the dark page's outline is not Surface2"
    rg -qiP 'this\.\w+\?"#(?:61){3}"' "$word" && fail "word: the stock dark page outline is left"
    pdfStock=$(rg -oP ',void 0,(\w+)\.(\w+)<<16\|\1\.(\w+)<<8\|\1\.(\w+)\)' ${stock}/editors/sdkjs/word/sdk-all.js || true)
    pdfNow=$(rg -oP ',void 0,(\w+)\.(\w+)<<16\|\1\.(\w+)<<8\|\1\.(\w+)\)' $root/editors/sdkjs/word/sdk-all.js || true)
    [ -n "$pdfNow" ] && [ "$pdfNow" != "$pdfStock" ] || fail "word: the PDF page color is not swapped into the renderer's order"
    rg -qF ';window.ravnixPageOutline(' $root/editors/sdkjs/word/sdk-all.js || fail "word: the PDF pages get no outline"
    [ "$(rg -oF 'window.ravnixStyleImage(this.canvas)' $root/editors/sdkjs/word/sdk-all.js | wc -l)" = 2 ] || fail "word: the style gallery's previews do not go through the dark colors"
    node ${pageColorCheck} $root/editors/sdkjs/word || fail "word: a page's own color is wrong in the dark or the light mode"
    for sdk in ${lib.concatStringsSep " " sdks}; do
      for js in $root/editors/sdkjs/$sdk/sdk-all.js $root/editors/sdkjs/$sdk/sdk-all-min.js; do
        head -c 200 "$js" | rg -q '^window\.ravnixColors=' || fail "$js: the helper is not at the top"
        cp "$js" check.js && node --check check.js || fail "$js: does not parse after the patch"
      done
      js=$root/editors/sdkjs/$sdk/sdk-all.js
      rg -qUP '"rgb\("\s*\+\s*(\w+)\s*\+\s*","\s*\+\s*\1\s*\+\s*","\s*\+\s*\1\s*\+\s*"\)"' "$js" && fail "$sdk: a scroll color is still one grey level"
      [ "$(rg -oF 'window.ravnixShade(' "$js" | wc -l)" -ge 7 ] || fail "$sdk: the scroll colors do not go through the helper"
      rg -qF '=window.ravnixDarkContent(AscCommon.' "$js" || fail "$sdk: the dark colors do not go through the helper"
    done
    rg -qP 'this\.\w+=new \w+\(${lib.concatMapStringsSep "," toString (color.channels theme.roles.accent)}\)' $root/editors/sdkjs/cell/sdk-all.js \
      || fail "cell: the active-cell frame is not the accent"
    rg -qP 'this\.\w+=new \w+\(72,121,92\)' $root/editors/sdkjs/cell/sdk-all.js && fail "cell: the stock green frame is left"
    for sdk in word cell; do
      rg -qF '=window.ravnixDarkInk(AscCommon.' $root/editors/sdkjs/$sdk/sdk-all.js || fail "$sdk: near-black does not become the ink"
    done
    node ${helperCheck} || fail "the helper's colors are wrong"
    node ${templatesCheck} || fail "the row of templates is wrong"
    tail -c 8000 $root/index.html | tr -d '\n' | rg -qF 'show(false);})();</script></body></html>' || fail "start page: the row of templates is not at its end"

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
