# onlyoffice-select-theme (packages/onlyoffice-select-theme) sets UITheme in
# [General] of ONLYOFFICE's DesktopEditors.conf and touches nothing else:
#
#   - a file with ONLYOFFICE's own keys keeps them, in order, and gains the key;
#   - an existing UITheme is replaced, not doubled; a second run changes nothing;
#   - other sections and values with `=` in them stay as they are;
#   - a missing file and a missing directory are created; an empty file works;
#   - a link, a directory in the file's place and a read-only file are a
#     warning and exit 0, and the target is not changed;
#   - wrong usage is exit 2.
{ pkgs, ... }:
let
  select = pkgs.callPackage ../../packages/onlyoffice-select-theme { };
in
pkgs.runCommand "desktop-onlyoffice-select-theme" { } ''
  failed=0
  fail() { printf 'FAIL: %s\n' "$*"; failed=1; }
  run() { ${select}/bin/onlyoffice-select-theme "$@"; }
  expect() { # FILE, then the expected content
    printf '%s' "$2" > expected
    cmp -s "$1" expected || { fail "$1 is not as expected:"; cat "$1"; }
  }
  cd "$(mktemp -d)"

  printf '[General]\nopenPath=/home/u/Documents\ntitlebar=custom\ninstAppPort=13012\n' > own.conf
  run own.conf ravnix.json || fail "own.conf: exit $?"
  expect own.conf $'[General]\nopenPath=/home/u/Documents\ntitlebar=custom\ninstAppPort=13012\nUITheme=ravnix.json\n'

  printf '[General]\nUITheme=theme-dark\nfoo=a=b\n\n[Other]\nUITheme=keep\n' > set.conf
  run set.conf ravnix.json || fail "set.conf: exit $?"
  run set.conf ravnix.json || fail "set.conf, second run: exit $?"
  expect set.conf $'[General]\nUITheme=ravnix.json\nfoo=a=b\n\n[Other]\nUITheme=keep\n'

  : > empty.conf
  run empty.conf ravnix.json || fail "empty.conf: exit $?"
  expect empty.conf $'[General]\nUITheme=ravnix.json\n'

  run new/dir/DesktopEditors.conf ravnix.json || fail "missing directory: exit $?"
  expect new/dir/DesktopEditors.conf $'[General]\nUITheme=ravnix.json\n'

  # A file it must not write: a warning, exit 0, the target unchanged.
  printf '[General]\nUITheme=theme-dark\n' > target.conf
  ln -s target.conf link.conf
  run link.conf ravnix.json 2> err || fail "link: exit $?"
  grep -q 'is a link' err || fail "link: no warning"
  expect target.conf $'[General]\nUITheme=theme-dark\n'

  mkdir dir.conf
  run dir.conf ravnix.json 2> err || fail "directory: exit $?"
  grep -q 'not a file' err || fail "directory: no warning"

  mkdir ro && printf '[General]\nUITheme=theme-dark\n' > ro/ro.conf && chmod 0444 ro/ro.conf && chmod 0555 ro
  run ro/ro.conf ravnix.json 2> err || fail "read-only: exit $?"
  grep -q 'cannot write' err || fail "read-only: no warning"
  expect ro/ro.conf $'[General]\nUITheme=theme-dark\n'
  chmod 0755 ro

  # The builder runs under `set -e`, so the status is caught with ||.
  usage() { rc=0; run "$@" 2>/dev/null || rc=$?; [ "$rc" = 2 ]; }
  usage || fail "no arguments: not exit 2"
  usage own.conf || fail "one argument: not exit 2"
  usage "" ravnix.json || fail "empty CONF: not exit 2"
  usage own.conf "" || fail "empty THEME: not exit 2"

  [ "$failed" = 0 ] && touch $out || exit 1
''
