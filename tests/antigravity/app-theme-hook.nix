# packages/antigravity-app with a themeCss: the asar carries ravnix-theme.js
# and ravnix-theme.css, dist/main.js has the require as line 2 after the
# "use strict"; anchor, the unpacked set survives the repack, and the
# original app.asar.unpacked tree stays untouched (type, mode, size, paths).
# The build with themeCss null carries neither file and keeps main.js as it
# was. A stand-in asar whose main.js starts otherwise fails the patch step
# with a message naming the anchor, and one whose package.json main is not
# dist/main.js or whose type is module fails naming package.json; the asar
# is left alone. A stand-in with no unpacked files patches successfully, and
# ravnix-theme.js passes node --check.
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
  testCss = pkgs.writeText "test-ravnix-theme.css" ":root { --primary: red !important; }\n";
  patched = package.override { themeCss = testCss; };
  ravnixThemeJs = ../../packages/antigravity-app/ravnix-theme.js;
in
pkgs.runCommand "antigravity-app-theme-hook"
  {
    nativeBuildInputs = [
      pkgs.asar
      pkgs.coreutils
      pkgs.diffutils
      pkgs.findutils
      pkgs.gawk
      pkgs.gnugrep
      pkgs.gnused
      pkgs.jq
      pkgs.nodejs
    ];
  }
  ''
    set -eu
    fail() {
      echo "app-theme-hook: $*" >&2
      exit 1
    }
    top=$PWD

    # ravnix-theme.js is valid JavaScript.
    node --check ${ravnixThemeJs} || fail "ravnix-theme.js fails node --check"

    patched_asar=${patched}/lib/antigravity-app/resources/app.asar
    unpatched_asar=${package}/lib/antigravity-app/resources/app.asar
    test -f "$patched_asar" || fail "the patched asar is missing"
    test -f "$unpatched_asar" || fail "the unpatched asar is missing"

    # The patched asar lists the theme files and has the require on line 2.
    asar list "$patched_asar" > patched-list.txt
    grep -qxF '/dist/ravnix-theme.js' patched-list.txt \
      || fail "the patched asar does not list dist/ravnix-theme.js"
    grep -qxF '/dist/ravnix-theme.css' patched-list.txt \
      || fail "the patched asar does not list dist/ravnix-theme.css"

    mkdir -p got/css got/js got/main
    (cd got/main && asar extract-file "$patched_asar" dist/main.js)
    first=$(sed -n '1p' got/main/main.js)
    second=$(sed -n '2p' got/main/main.js)
    [ "$first" = '"use strict";' ] \
      || fail "the patched main.js line 1 is '$first', not the anchor"
    [ "$second" = "require('./ravnix-theme.js');" ] \
      || fail "the patched main.js line 2 is '$second', not the require"
    (cd got/css && asar extract-file "$patched_asar" dist/ravnix-theme.css)
    cmp -s got/css/ravnix-theme.css ${testCss} \
      || fail "the patched asar's ravnix-theme.css is not the CSS handed in"
    (cd got/js && asar extract-file "$patched_asar" dist/ravnix-theme.js)
    cmp -s got/js/ravnix-theme.js ${ravnixThemeJs} \
      || fail "the patched asar's ravnix-theme.js is not packages/antigravity-app/ravnix-theme.js"

    # The repack keeps the same unpacked set and marks no theme file unpacked.
    asar list -i "$unpatched_asar" | grep '^unpack' | sort > unpack-before.txt
    [ -s unpack-before.txt ] || fail "the unpatched asar lists no unpacked files"
    asar list -i "$patched_asar" | grep '^unpack' | sort > unpack-after.txt
    diff -u unpack-before.txt unpack-after.txt \
      || fail "the patched asar changed the unpacked set"
    if grep -q '^unpack.*ravnix-theme' unpack-after.txt; then
      fail "a theme file is marked unpacked"
    fi

    # The original app.asar.unpacked tree stays untouched: the patch only adds
    # packed files, so every file keeps its type, mode, size and path. A
    # directory's size is left out: it is the disk's own affair, and two equal
    # directories can differ in it.
    unpacked_before=${package}/lib/antigravity-app/resources/app.asar.unpacked
    unpacked_after=${patched}/lib/antigravity-app/resources/app.asar.unpacked
    test -d "$unpacked_before" || fail "the unpatched app.asar.unpacked is missing"
    test -d "$unpacked_after" || fail "the patched app.asar.unpacked is missing"
    (cd "$unpacked_before" && find . -mindepth 1 \( -type d -printf '%y %m - %P\n' -o -printf '%y %m %s %P\n' \) | sort) > unpack-tree-before.txt
    (cd "$unpacked_after" && find . -mindepth 1 \( -type d -printf '%y %m - %P\n' -o -printf '%y %m %s %P\n' \) | sort) > unpack-tree-after.txt
    [ -s unpack-tree-before.txt ] || fail "the unpatched app.asar.unpacked tree is empty"
    diff -u unpack-tree-before.txt unpack-tree-after.txt \
      || fail "the patched app.asar.unpacked changed type, mode, size or path"

    # The unpatched build has neither file and main.js is untouched.
    asar list "$unpatched_asar" > unpatched-list.txt
    if grep -qxF '/dist/ravnix-theme.js' unpatched-list.txt; then
      fail "the unpatched asar lists dist/ravnix-theme.js"
    fi
    if grep -qxF '/dist/ravnix-theme.css' unpatched-list.txt; then
      fail "the unpatched asar lists dist/ravnix-theme.css"
    fi
    mkdir -p got/unpatched
    (cd got/unpatched && asar extract-file "$unpatched_asar" dist/main.js)
    [ "$(sed -n '1p' got/unpatched/main.js)" = '"use strict";' ] \
      || fail "the unpatched main.js does not start with the anchor"
    [ "$(sed -n '2p' got/unpatched/main.js)" != "require('./ravnix-theme.js');" ] \
      || fail "the unpatched main.js has the theme require"

    # A stand-in asar: patch it, keep its unpacked file, and insert the require.
    mkdir -p stand/dist stand/native
    printf '"use strict";\nconsole.log("main");\n' > stand/dist/main.js
    printf '{"name":"stand","main":"dist/main.js"}\n' > stand/package.json
    printf 'addon' > stand/native/addon.node
    asar pack stand stand.asar --unpack '*.node'
    cp stand.asar stand-before.asar
    ${package.passthru.patchAsar} "$PWD/stand.asar" ${testCss} \
      || fail "the patch step failed on a stand-in asar"
    test ! -e stand.asar.new || fail "the patch step left stand.asar.new behind"
    test ! -e stand.asar.new.unpacked \
      || fail "the patch step left stand.asar.new.unpacked behind"
    asar list -i stand.asar > stand-list.txt
    grep -qxF 'unpack : /native/addon.node' stand-list.txt \
      || fail "the repacked stand-in lost the unpack flag of native/addon.node"
    test -f stand.asar.unpacked/native/addon.node \
      || fail "the repacked stand-in has no app.asar.unpacked/native/addon.node"
    [ "$(cat stand.asar.unpacked/native/addon.node)" = "addon" ] \
      || fail "the unpacked file's content changed"
    asar list stand.asar > stand-plain.txt
    grep -qxF '/dist/ravnix-theme.js' stand-plain.txt \
      || fail "the patched stand-in does not list dist/ravnix-theme.js"
    grep -qxF '/dist/ravnix-theme.css' stand-plain.txt \
      || fail "the patched stand-in does not list dist/ravnix-theme.css"
    mkdir -p got/stand
    (cd got/stand && asar extract-file "$top/stand.asar" dist/main.js)
    [ "$(sed -n '2p' got/stand/main.js)" = "require('./ravnix-theme.js');" ] \
      || fail "the patched stand-in main.js line 2 is not the require"

    # A stand-in asar with no unpacked files patches successfully and grows no
    # unpacked directory.
    mkdir -p plain/dist
    printf '"use strict";\nconsole.log("plain");\n' > plain/dist/main.js
    printf '{"name":"plain","main":"dist/main.js","type":"commonjs"}\n' > plain/package.json
    asar pack plain plain.asar
    ${package.passthru.patchAsar} "$PWD/plain.asar" ${testCss} \
      || fail "the patch step failed on a stand-in asar with no unpacked files"
    test ! -e plain.asar.unpacked \
      || fail "the patched plain stand-in gained an unpacked directory"
    test ! -e plain.asar.new || fail "the patch step left plain.asar.new behind"
    asar list plain.asar > plain-list.txt
    grep -qxF '/dist/ravnix-theme.js' plain-list.txt \
      || fail "the patched plain stand-in does not list dist/ravnix-theme.js"
    grep -qxF '/dist/ravnix-theme.css' plain-list.txt \
      || fail "the patched plain stand-in does not list dist/ravnix-theme.css"
    mkdir -p got/plain
    (cd got/plain && asar extract-file "$top/plain.asar" dist/main.js)
    [ "$(sed -n '2p' got/plain/main.js)" = "require('./ravnix-theme.js');" ] \
      || fail "the patched plain stand-in main.js line 2 is not the require"

    # A stand-in whose main.js starts otherwise fails, naming the anchor, and
    # its asar is left alone.
    mkdir -p bad/dist
    printf 'console.log("not strict");\n' > bad/dist/main.js
    printf '{"name":"bad","main":"dist/main.js"}\n' > bad/package.json
    asar pack bad bad.asar
    cp bad.asar bad-before.asar
    set +e
    message=$(${package.passthru.patchAsar} "$PWD/bad.asar" ${testCss} 2>&1)
    status=$?
    set -e
    [ "$status" -ne 0 ] || fail "the patch step accepted a main.js without the anchor"
    case "$message" in
      *'"use strict";'*) ;;
      *) fail "the anchor refusal does not name the anchor: $message" ;;
    esac
    cmp -s bad.asar bad-before.asar \
      || fail "the failed patch step changed the asar"

    # A main.js that is missing fails naming the anchor too.
    mkdir -p missing/dist
    printf 'other\n' > missing/dist/other.js
    printf '{"name":"missing","main":"dist/main.js"}\n' > missing/package.json
    asar pack missing missing.asar
    set +e
    message=$(${package.passthru.patchAsar} "$PWD/missing.asar" ${testCss} 2>&1)
    status=$?
    set -e
    [ "$status" -ne 0 ] || fail "the patch step accepted an asar without dist/main.js"
    case "$message" in
      *'"use strict";'*) ;;
      *) fail "the missing-main refusal does not name the anchor: $message" ;;
    esac

    # package.json main other than dist/main.js fails, naming package.json,
    # and the asar is left alone: the require is inserted at line 2, and
    # Electron would load another entry file.
    mkdir -p wrongmain/dist
    printf '"use strict";\nconsole.log("wrongmain");\n' > wrongmain/dist/main.js
    printf '{"name":"wrongmain","main":"dist/other.js"}\n' > wrongmain/package.json
    asar pack wrongmain wrongmain.asar
    cp wrongmain.asar wrongmain-before.asar
    set +e
    message=$(${package.passthru.patchAsar} "$PWD/wrongmain.asar" ${testCss} 2>&1)
    status=$?
    set -e
    [ "$status" -ne 0 ] || fail "the patch step accepted package.json main dist/other.js"
    case "$message" in
      *package.json*) ;;
      *) fail "the wrong-main refusal does not name package.json: $message" ;;
    esac
    case "$message" in
      *dist/main.js*) ;;
      *) fail "the wrong-main refusal does not name dist/main.js: $message" ;;
    esac
    cmp -s wrongmain.asar wrongmain-before.asar \
      || fail "the failed wrong-main patch changed the asar"

    # package.json type module fails: a require on line 2 of an ES module
    # throws before the try in ravnix-theme.js and the App would not start.
    mkdir -p esm/dist
    printf '"use strict";\nconsole.log("esm");\n' > esm/dist/main.js
    printf '{"name":"esm","main":"dist/main.js","type":"module"}\n' > esm/package.json
    asar pack esm esm.asar
    cp esm.asar esm-before.asar
    set +e
    message=$(${package.passthru.patchAsar} "$PWD/esm.asar" ${testCss} 2>&1)
    status=$?
    set -e
    [ "$status" -ne 0 ] || fail "the patch step accepted package.json type module"
    case "$message" in
      *package.json*) ;;
      *) fail "the type-module refusal does not name package.json: $message" ;;
    esac
    case "$message" in
      *module*) ;;
      *) fail "the type-module refusal does not name module: $message" ;;
    esac
    cmp -s esm.asar esm-before.asar \
      || fail "the failed type-module patch changed the asar"

    # An asar with no package.json fails naming package.json, leaving the asar
    # alone.
    mkdir -p nopkg/dist
    printf '"use strict";\n' > nopkg/dist/main.js
    asar pack nopkg nopkg.asar
    cp nopkg.asar nopkg-before.asar
    set +e
    message=$(${package.passthru.patchAsar} "$PWD/nopkg.asar" ${testCss} 2>&1)
    status=$?
    set -e
    [ "$status" -ne 0 ] || fail "the patch step accepted an asar without package.json"
    case "$message" in
      *package.json*) ;;
      *) fail "the missing-package.json refusal does not name it: $message" ;;
    esac
    cmp -s nopkg.asar nopkg-before.asar \
      || fail "the failed missing-package.json patch changed the asar"

    touch "$out"
  ''
