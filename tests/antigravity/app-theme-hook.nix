# packages/antigravity-app with a themeCss: the asar carries ravnix-theme.js
# and ravnix-theme.css, dist/main.js has the require as line 2 after the
# "use strict"; anchor, and the unpacked set survives the repack. The build
# with themeCss null carries neither file and keeps main.js as it was. A
# stand-in asar whose main.js starts otherwise fails the patch step with a
# message naming the anchor, and ravnix-theme.js passes node --check.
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

    # The repack keeps every unpacked file of the original unpacked and marks
    # no other file unpacked, so app.asar.unpacked keeps working.
    asar list -i "$unpatched_asar" | grep '^unpack' | sort > unpack-before.txt || true
    asar list -i "$patched_asar" | grep '^unpack' | sort > unpack-after.txt || true
    diff -u unpack-before.txt unpack-after.txt \
      || fail "the patched asar changed the unpacked set"
    if grep -q '^unpack.*ravnix-theme' unpack-after.txt; then
      fail "a theme file is marked unpacked"
    fi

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
    printf 'addon' > stand/native/addon.node
    asar pack stand stand.asar --unpack '*.node'
    cp stand.asar stand-before.asar
    ${package.passthru.patchAsar} "$PWD/stand.asar" ${testCss} \
      || fail "the patch step failed on a stand-in asar"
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

    # A stand-in whose main.js starts otherwise fails, naming the anchor, and
    # its asar is left alone.
    mkdir -p bad/dist
    printf 'console.log("not strict");\n' > bad/dist/main.js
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

    touch "$out"
  ''
